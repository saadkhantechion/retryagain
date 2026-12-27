package retryagain.common

import cats.effect.IO
import scalikejdbc.*

import java.time.Instant
import retryagain.domain.TenantContext

trait RetentionRepositoryDefault extends RetentionRepository:
  lazy val database: TenantDatabase
  lazy val tenant: TenantContext

  def redactResolved(cutoff: Instant, limit: Int): IO[Int] = database.localTx(tenant) { implicit session =>
    require(limit > 0)
    // Keep scoped identity and terminal state so replays cannot resurrect a resolved failure.
    sql"""with candidates as (
          select t.transaction_id,r.retry_management_id from transactions t
          join retry_management r using(service,grp,id)
          where t.status='SUCCESS' and r.state='RESOLVED' and r.updated_at <= $cutoff
            and t.redacted_at is null
          order by r.updated_at,r.retry_management_id limit $limit for update of t skip locked
        ), snapshots as (
          update retry_management r set callback_snapshot=null
          from candidates c where r.retry_management_id=c.retry_management_id
        )
        update transactions t set original=null,redacted_at=now(),
          original_context=jsonb_build_object('contractVersion',t.contract_version)
          from candidates c where t.transaction_id=c.transaction_id""".update.apply()
  }
