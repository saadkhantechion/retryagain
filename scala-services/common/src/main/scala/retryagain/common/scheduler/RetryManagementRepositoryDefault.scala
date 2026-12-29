package retryagain.common.scheduler

import retryagain.common.database.RequestDatabase

import cats.effect.IO
import scalikejdbc.*

import java.time.Instant
import java.util.UUID

trait RetryManagementRepositoryDefault extends RetryManagementRepository:
  lazy val database: RequestDatabase

  def closeIneligible(schedulerId: UUID, now: Instant, limit: Int): IO[Int] = database.localTx { implicit session =>
    require(limit > 0, "Batch limit must be positive")
    // Deadlines can precede the first due time. Never take work away from a live executor.
    sql"""with candidates as (
              select r.retry_management_id,
                     case when r.expires_at <= $now then 'EXPIRED' else 'EXHAUSTED' end as next_state
              from retry_management r
              join policies p on p.policy_id=r.policy_id
              join schedulers s on s.id=p.scheduler_id and s.running
              join transactions t on (t.service,t.grp,t.id)=(r.service,r.grp,r.id)
              where p.scheduler_id=cast(${schedulerId.toString} as uuid) and t.status='FAILED'
                and ((r.state in ('MANUAL','PENDING','QUEUED') and r.expires_at <= $now)
                     or (r.state='PENDING' and r.attempts >= r.retry_limit))
              order by r.retry_management_id
              limit $limit for update of r skip locked for share of s,p skip locked
            )
            update retry_management r set state=c.next_state, due=null,
              revision=r.revision+1, updated_at=$now
            from candidates c where r.retry_management_id=c.retry_management_id""".update.apply()
  }

  def runningSchedulers(): IO[List[UUID]] = database.readOnly { implicit session =>
    sql"select id from schedulers where running order by id".map(row => UUID.fromString(row.string(1))).list.apply()
  }

  def recoverLeases(schedulerId: UUID, now: Instant, limit: Int): IO[Int] = database.localTx { implicit session =>
    require(limit > 0)
    sql"""with abandoned as (
            select r.retry_management_id,r.lease_owner,
              case when r.expires_at <= $now then 'EXPIRED'
                   when r.attempts >= r.retry_limit then 'EXHAUSTED' else 'PENDING' end as next_state
            from retry_management r
            join policies p on p.policy_id=r.policy_id
            join schedulers s on s.id=p.scheduler_id
            join transactions t on t.service=r.service and t.grp=r.grp
            where t.id=r.id and t.status='FAILED' and s.running and s.id=cast(${schedulerId.toString} as uuid)
              and r.state='EXECUTING' and r.lease_until <= $now
            order by r.lease_until,r.retry_management_id limit $limit
            for update of r skip locked for share of s,p skip locked
          ), history as (
            update retry_attempts h set outcome='ABANDONED',completed_at=$now
            from abandoned a where h.retry_management_id=a.retry_management_id
              and h.execution_id::text=a.lease_owner and h.outcome='STARTED'
          )
          update retry_management r set state=a.next_state,lease_owner=null,lease_until=null,
            due=case when a.next_state='PENDING' then retry_open_at(cast($now as timestamptz),r.calendar_snapshot) else null end,revision=r.revision+1,updated_at=$now
          from abandoned a where r.retry_management_id=a.retry_management_id""".update.apply()
  }

  def claimDue(schedulerId: UUID, now: Instant, limit: Int): IO[Int] = database.localTx { implicit session =>
    require(limit > 0)
    // Lock membership and running state until the outbox insert commits.
    sql"""with eligible as (
            select r.retry_management_id
            from schedulers s
            join policies p on p.scheduler_id=s.id
            join retry_management r on r.policy_id=p.policy_id
            join transactions t on (t.service,t.grp,t.id)=(r.service,r.grp,r.id)
            where not p.paused and s.id=cast(${schedulerId.toString} as uuid) and s.running
              and t.status='FAILED' and r.state='PENDING' and r.due <= $now
              and (r.calendar_snapshot is null or retry_open_at($now,r.calendar_snapshot)=$now)
              and (r.expires_at is null or r.expires_at > $now) and r.attempts < r.retry_limit
            order by r.due,r.retry_management_id limit $limit
            for update of r skip locked for share of s,p skip locked
          ), claimed as (
            update retry_management r set state='QUEUED',due=null,revision=r.revision+1,updated_at=$now
            from eligible e where r.retry_management_id=e.retry_management_id
            returning r.retry_management_id,r.revision
          )
          insert into retry_outbox(retry_management_id,revision,created_at)
          select retry_management_id,revision,$now from claimed""".update.apply()
  }
