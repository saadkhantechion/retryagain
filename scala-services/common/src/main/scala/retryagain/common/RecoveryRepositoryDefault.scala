package retryagain.common

import cats.effect.IO
import retryagain.domain.Scope
import retryagain.smithy.api.recovery.*
import scalikejdbc.*
import smithy4s.time.Timestamp

import java.util.UUID

trait RecoveryRepositoryDefault extends RecoveryRepository:
  lazy val database: RequestDatabase

  private def summary(row: WrappedResultSet): RecoverySummary =
    RecoverySummary(
      UUID.fromString(row.string("id")),
      row.string("status"),
      row.string("state"),
      row.long("revision"),
      row.int("attempts"),
      row.int("retry_limit"),
      row.boolean("paused"),
      row.stringOpt("correlation_id"),
      row.timestampOpt("due").map(t => Timestamp.fromInstant(t.toInstant)),
      row.timestampOpt("expires_at").map(t => Timestamp.fromInstant(t.toInstant))
    )

  private val projection = sqls"""t.id,t.status,t.correlation_id,r.state,r.revision,r.attempts,
    r.retry_limit,r.due,r.expires_at,p.paused"""
  private val tables = sqls"""transactions t join retry_management r using(service,grp,id)
    join policies p on p.policy_id=r.policy_id"""

  def find(scope: Scope, id: UUID): IO[Option[RecoveryDetail]] = database.readOnly { implicit session =>
    val rows = sql"""select $projection,a.execution_id,a.attempt_number,a.callback_type,a.outcome,
          a.started_at,a.completed_at,a.http_status from $tables
          left join (select * from retry_attempts union all select * from archived_attempts) a on a.retry_management_id=r.retry_management_id
          where t.service=${scope.service} and t.grp=${scope.group} and t.id=cast(${id.toString} as uuid)
          order by a.started_at,a.execution_id"""
      .map { row =>
        val attempt = row.stringOpt("execution_id").map { execution =>
          Attempt(
            UUID.fromString(execution),
            row.int("attempt_number"),
            row.string("callback_type"),
            row.string("outcome"),
            Timestamp.fromInstant(row.timestamp("started_at").toInstant),
            row.timestampOpt("completed_at").map(t => Timestamp.fromInstant(t.toInstant)),
            row.intOpt("http_status")
          )
        }
        summary(row) -> attempt
      }
      .list
      .apply()
    rows.headOption.map(first => RecoveryDetail(first._1, rows.flatMap(_._2)))
  }

  def search(scope: Scope, correlationId: String): IO[List[RecoverySummary]] = database.readOnly { implicit session =>
    sql"""select $projection from $tables where t.service=${scope.service} and t.grp=${scope.group}
        and t.correlation_id=$correlationId order by t.transaction_id desc""".map(summary).list.apply()
  }

  def audit(scope: Scope): IO[List[AuditEntry]] = database.readOnly { implicit session =>
    sql"""select action,actor,reason,recorded_at,id,revision from recovery_audit
          where service=${scope.service} and grp=${scope.group} order by audit_id desc"""
      .map { row =>
        AuditEntry(
          row.string("action"),
          row.string("actor"),
          row.string("reason"),
          Timestamp.fromInstant(row.timestamp("recorded_at").toInstant),
          row.stringOpt("id").map(UUID.fromString),
          row.longOpt("revision")
        )
      }
      .list
      .apply()
  }

  private def record(
      scope: Scope,
      action: OperatorAction,
      kind: String,
      id: Option[UUID] = None,
      revision: Option[Long] = None
  )(using DBSession): Unit =
    sql"""insert into recovery_audit(service,grp,action,actor,reason,id,revision)
          values(${scope.service},${scope.group},$kind,${action.actor},${action.reason},
          cast(${id.map(_.toString)} as uuid),$revision)""".update.apply()
    ()

  def setPaused(scope: Scope, paused: Boolean, action: OperatorAction): IO[Unit] = database.localTx {
    implicit session =>
      val current = sql"""select paused from policies where service=${scope.service} and grp=${scope.group}
        for update""".map(_.boolean(1)).single.apply().getOrElse(throw RecoveryNotFound())
      if current == paused then throw RecoveryConflict()
      sql"""update policies set paused=$paused where service=${scope.service} and grp=${scope.group}""".update.apply()
      // Invalidate already published references. A running callback retains its lease.
      if paused then sql"""update retry_management set state='PENDING',due=now(),revision=revision+1,updated_at=now()
          where service=${scope.service} and grp=${scope.group} and state='QUEUED'""".update.apply()
      record(scope, action, if paused then "PAUSE" else "RESUME")
  }

  def replay(scope: Scope, id: UUID, expectedRevision: Long, action: OperatorAction): IO[Unit] =
    database.localTx { implicit session =>
      val paused = sql"""select paused from policies where service=${scope.service} and grp=${scope.group}
        for share""".map(_.boolean(1)).single.apply().getOrElse(throw RecoveryNotFound())
      val status = sql"""select status from transactions where service=${scope.service} and grp=${scope.group}
        and id=cast(${id.toString} as uuid) for update"""
        .map(_.string(1))
        .single
        .apply()
        .getOrElse(throw RecoveryNotFound())
      if paused || status != "FAILED" then throw RecoveryConflict()
      val revision = sql"""update retry_management set state='PENDING',retry_limit=retry_limit+1,
          due=statement_timestamp(),revision=revision+1,updated_at=statement_timestamp()
          where service=${scope.service} and grp=${scope.group} and id=cast(${id.toString} as uuid)
            and state='EXHAUSTED' and revision=$expectedRevision and retry_limit < 2147483647
            and callback_snapshot is not null and interval_snapshot is not null
            and (expires_at is null or expires_at>statement_timestamp())
          returning revision""".map(_.long(1)).single.apply().getOrElse(throw RecoveryConflict())
      record(scope, action, "REPLAY", Some(id), Some(revision))
    }

  def metrics: IO[OperationalMetrics] = database.readOnly { implicit session =>
    sql"""with eligible as (
              select r.due from retry_management r
              join policies p on p.policy_id=r.policy_id
              join schedulers s on s.id=p.scheduler_id
              where s.running and not p.paused and r.state='PENDING' and r.due <= now()
                and (r.expires_at is null or r.expires_at > now())
            )
            select count(*) as overdue,
              coalesce(floor(extract(epoch from now()-min(due))),0)::bigint as lag_seconds,
              (select count(*) from retry_management where state='QUEUED') as queued,
              (select count(*) from (select * from retry_attempts union all select * from archived_attempts) history where outcome in ('FAILED','TIMEOUT','ABANDONED')
                and completed_at > now()-interval '5 minutes' and completed_at <= now()) as failures,
              (select count(*) from retry_management where state='EXHAUSTED') as exhausted
            from eligible"""
      .map(row =>
        OperationalMetrics(
          row.long("overdue"),
          row.long("lag_seconds"),
          row.long("queued"),
          row.long("failures"),
          row.long("exhausted")
        )
      )
      .single
      .apply()
      .get
  }

  def dashboard(filter: DashboardFilter): IO[Dashboard] = database.snapshot { implicit session =>
    val scope = sqls
      .toAndConditionOpt(
        filter.service.map(v => sqls"t.service=$v"),
        filter.group.map(v => sqls"t.grp=$v"),
        filter.search.map(v => sqls"(t.correlation_id=$v or t.id::text=lower($v))")
      )
      .getOrElse(sqls"true")
    val counts = sql"""select r.state,count(*) from $tables where $scope group by r.state"""
      .map(row => row.string(1) -> row.long(2))
      .list
      .apply()
      .toMap
      .withDefaultValue(0L)
    val backlog = counts("PENDING") + counts("QUEUED") + counts("EXECUTING")
    val (condition, total) = filter.state match
      case Some("BACKLOG") => (sqls"r.state in ('PENDING','QUEUED','EXECUTING')", backlog)
      case Some(value)     => (sqls"r.state=$value", counts(value))
      case None            => (sqls"true", counts.values.sum)
    val rows = sql"""select $projection,t.service,t.grp,r.updated_at from $tables
          where $scope and $condition order by r.updated_at desc,r.retry_management_id desc
          limit 25 offset ${filter.offset}"""
      .map { row =>
        DashboardRow(
          row.string("service"),
          row.string("grp"),
          summary(row),
          Timestamp.fromInstant(row.timestamp("updated_at").toInstant)
        )
      }
      .list
      .apply()
    Dashboard(backlog, counts("EXHAUSTED"), counts("EXPIRED"), counts("RESOLVED"), total, rows)
  }
