package retryagain.common.recovery

import retryagain.common.bulk.BulkSql
import retryagain.common.database.RequestDatabase

import cats.effect.IO
import retryagain.domain.Scope
import retryagain.smithy.api.recovery.*
import scalikejdbc.*
import smithy4s.time.Timestamp
import smithy4s.json.Json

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

  def find(scope: Scope, id: UUID, includePayload: Boolean): IO[Option[RecoveryDetail]] = database.readOnly {
    implicit session =>
      // Return a potentially large payload only once across the joined attempt history.
      val payload =
        if includePayload then sqls"""case when row_number() over w = 1 then t.original end"""
        else sqls"null::text"
      val rows =
        sql"""select $projection,$payload as payload,t.payload_is_json,a.execution_id,a.attempt_number,a.callback_type,a.outcome,
          a.started_at,a.completed_at,a.http_status,e.purged_at from $tables
          left join archive_entries e on e.retry_management_id=r.retry_management_id
          left join (select * from retry_attempts union all select * from archived_attempts) a on a.retry_management_id=r.retry_management_id
          where t.service=${scope.service} and t.grp=${scope.group} and t.id=cast(${id.toString} as uuid)
          window w as (order by a.started_at,a.execution_id)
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
            (summary(row), attempt, row.stringOpt("payload"), row.boolean("payload_is_json"), row.timestampOpt("purged_at").map(t => Timestamp.fromInstant(t.toInstant)))
          }
          .list
          .apply()
      rows.headOption.map { case (transaction, _, original, isJson, purgedAt) =>
        RecoveryDetail(transaction, rows.flatMap(_._2), purgedAt, original, original.map(_ => isJson))
      }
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
      if paused then
        sql"""update retry_management set state='PENDING',due=retry_open_at(now(),calendar_snapshot),revision=revision+1,updated_at=now()
          where service=${scope.service} and grp=${scope.group} and state='QUEUED'""".update.apply()
      record(scope, action, if paused then "PAUSE" else "RESUME")
  }

  def intervene(
      command: Intervention,
      scope: Scope,
      id: UUID,
      expectedRevision: Long,
      action: OperatorAction
  ): IO[Unit] =
    database.localTx { implicit session =>
      val paused = sql"""select paused from policies where service=${scope.service} and grp=${scope.group}
        for share""".map(_.boolean(1)).single.apply().getOrElse(throw RecoveryNotFound())
      val status = sql"""select status from transactions where service=${scope.service} and grp=${scope.group}
        and id=cast(${id.toString} as uuid) for update"""
        .map(_.string(1))
        .single
        .apply()
        .getOrElse(throw RecoveryNotFound())
      if (paused && command != Intervention.QUARANTINE) || status != "FAILED" then throw RecoveryConflict()
      val (changes, allowed) = command match
        case Intervention.QUARANTINE =>
          (sqls"state='QUARANTINED',due=null", sqls"state in ('PENDING','MANUAL','QUEUED','EXHAUSTED')")
        case Intervention.RELEASE =>
          (
            sqls"""state=case when attempts<retry_limit then 'PENDING' else 'EXHAUSTED' end,
            due=case when attempts<retry_limit then retry_open_at(statement_timestamp(),calendar_snapshot) end""",
            sqls"state='QUARANTINED' and (expires_at is null or expires_at>statement_timestamp())"
          )
        case Intervention.OVERRIDE_EXPIRY =>
          (
            sqls"""expires_at=statement_timestamp()+interval '24 hours',due=null,
            state=case when state='QUARANTINED' then state when attempts<retry_limit then 'MANUAL' else 'EXHAUSTED' end""",
            sqls"state in ('EXPIRED','EXHAUSTED','MANUAL','PENDING','QUEUED','QUARANTINED') and expires_at<=statement_timestamp()"
          )
        case Intervention.REPLAY =>
          (
            sqls"""state='PENDING',retry_limit=retry_limit+case when state='EXHAUSTED' then 1 else 0 end,
            due=retry_open_at(statement_timestamp(),calendar_snapshot)""",
            sqls"""((state='EXHAUSTED' and retry_limit < 2147483647) or (state='MANUAL' and attempts<retry_limit))
            and (expires_at is null or expires_at>statement_timestamp())"""
          )
      val revision =
        sql"""update retry_management set $changes,revision=revision+1,updated_at=statement_timestamp()
          where service=${scope.service} and grp=${scope.group} and id=cast(${id.toString} as uuid)
            and revision=$expectedRevision and ($allowed)
            and callback_snapshot is not null and interval_snapshot is not null
          returning revision""".map(_.long(1)).single.apply().getOrElse(throw RecoveryConflict())
      record(scope, action, command.toString, Some(id), Some(revision))
    }

  def metrics: IO[OperationalMetrics] = database.readOnly { implicit session =>
    sql"""with eligible as (
              select r.due from retry_management r
              join policies p on p.policy_id=r.policy_id
              join schedulers s on s.id=p.scheduler_id
              where s.running and not p.paused and r.state='PENDING' and r.due <= now() and (r.calendar_snapshot is null or retry_open_at(now(),r.calendar_snapshot)=now())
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

  private def conditions(filter: RecoveryFilter): SQLSyntax =
    val date = if filter.dateField.contains("attempted") then sqls"r.last_attempt_at" else sqls"t.occurred_at"
    def time(value: String) = java.sql.Timestamp.from(java.time.Instant.parse(value))
    sqls
      .toAndConditionOpt(
        filter.service.map(v => sqls"t.service=$v"),
        filter.group.map(v => sqls"t.grp=$v"),
        filter.failureCode.map(v => sqls"t.failure_code=$v"),
        filter.minAttempts.map(v => sqls"r.attempts >= $v"),
        filter.maxAttempts.map(v => sqls"r.attempts <= $v"),
        filter.fromTime.map(v => sqls"$date >= ${time(v)}"),
        filter.toTime.map(v => sqls"$date < ${time(v)}"),
        filter.search.map(v => sqls"(t.correlation_id=$v or t.id::text=lower($v))")
      )
      .getOrElse(sqls"true")

  private def stateCondition(filter: RecoveryFilter): SQLSyntax = filter.state match
    case Some("BACKLOG") => sqls"r.state in ('MANUAL','PENDING','QUEUED','EXECUTING')"
    case Some(value)     => sqls"r.state=$value"
    case None            => sqls"true"

  def report(
      fromDate: java.time.LocalDate,
      untilDate: java.time.LocalDate,
      service: Option[String],
      group: Option[String]
  ): IO[RecoveryReport] =
    database.snapshot { implicit session =>
      val scope = sqls
        .toAndConditionOpt(service.map(v => sqls"r.service=$v"), group.map(v => sqls"r.grp=$v"))
        .getOrElse(sqls"true")
      val start = java.sql.Timestamp.from(fromDate.atStartOfDay(java.time.ZoneOffset.UTC).toInstant)
      val end   = java.sql.Timestamp.from(untilDate.atStartOfDay(java.time.ZoneOffset.UTC).toInstant)
      // Aggregate registrations and deliveries separately so multiple attempts never multiply recoveries.
      val rows = sql"""with days as (
        select cast(${fromDate.toString} as date) + n as day from generate_series(0,${(untilDate.toEpochDay - fromDate.toEpochDay).toInt - 1}) n
      ), registrations as (
        select (r.created_at at time zone 'UTC')::date as day, count(*) as registered,
          count(*) filter(where state='RESOLVED') as resolved,
          count(*) filter(where state='EXHAUSTED') as exhausted,
          count(*) filter(where state='EXPIRED') as expired,
          count(*) filter(where state='QUARANTINED') as quarantined,
          sum(extract(epoch from updated_at-created_at)) filter(where state='RESOLVED') as seconds
        from retry_management r where $scope and r.created_at>=$start and r.created_at<$end group by 1
      ), activity as (
        select (a.started_at at time zone 'UTC')::date as day,count(*) as attempts,
          count(*) filter(where outcome='DELIVERED') as delivered,
          count(*) filter(where outcome in ('FAILED','TIMEOUT','ABANDONED')) as unsuccessful
        from (select retry_management_id,started_at,outcome from retry_attempts
              union all select retry_management_id,started_at,outcome from archived_attempts) a
        join retry_management r using(retry_management_id)
        where $scope and a.started_at>=$start and a.started_at<$end group by 1
      ) select to_char(day,'YYYY-MM-DD'),coalesce(sum(registered),0),coalesce(sum(resolved),0),
        coalesce(sum(exhausted),0),coalesce(sum(expired),0),coalesce(sum(quarantined),0),
        coalesce(sum(attempts),0),coalesce(sum(delivered),0),coalesce(sum(unsuccessful),0),
        round(sum(seconds)/nullif(sum(resolved),0))
        from days left join registrations using(day) left join activity using(day)
        group by rollup(day) order by day nulls first"""
        .map { row =>
          val registered = row.long(2)
          val resolved   = row.long(3)
          row.stringOpt(1) -> RecoveryMetrics(
            registered,
            resolved,
            registered - resolved,
            row.long(4),
            row.long(5),
            row.long(6),
            row.long(7),
            row.long(8),
            row.long(9),
            row.longOpt(10)
          )
        }
        .list
        .apply()
      RecoveryReport(rows.head._2, rows.collect { case (Some(day), metrics) => RecoveryDay(day, metrics) })
    }

  def dashboard(filter: RecoveryFilter, offset: Int): IO[Dashboard] = database.snapshot { implicit session =>
    val scope = conditions(filter)
    val counts = sql"""select r.state,count(*) from $tables where $scope group by r.state"""
      .map(row => row.string(1) -> row.long(2))
      .list
      .apply()
      .toMap
      .withDefaultValue(0L)
    val backlog   = counts("MANUAL") + counts("PENDING") + counts("QUEUED") + counts("EXECUTING")
    val condition = stateCondition(filter)
    val total     = filter.state.fold(counts.values.sum)(v => if v == "BACKLOG" then backlog else counts(v))
    val rows = sql"""select $projection,t.service,t.grp,r.updated_at from $tables
          where $scope and $condition order by r.updated_at desc,r.retry_management_id desc
          limit 25 offset $offset"""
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

  def preview(
      filter: RecoveryFilter,
      allMatching: Boolean,
      selected: Option[List[SelectedRetry]],
      actor: String
  ): IO[BulkPreview] =
    database.localTx { implicit session =>
      val id      = UUID.randomUUID()
      val filters = Json.writeBlob(filter).toUTF8String
      val selection =
        if allMatching then sqls"true"
        else
          val keys = selected.getOrElse(Nil).map(k => Json.writeBlob(k).toUTF8String).mkString("[", ",", "]")
          sqls"""exists (select 1 from jsonb_to_recordset(cast($keys as jsonb))
          as x(service text, "group" text, "transactionUUID" uuid, revision bigint)
          where (x.service,x."group",x."transactionUUID",x.revision)=(r.service,r.grp,r.id,r.revision))"""
      sql"delete from bulk_retry where confirmed_at is null and expires_at <= now()".update.apply()
      sql"""with matches as materialized (
          select r.retry_management_id as rid,r.revision,r.state,r.service,r.grp,r.id,(${BulkSql.eligible}) as ok
          from $tables where ${conditions(filter)} and ${stateCondition(filter)} and $selection
        ), totals as (
          select count(*) as matched,count(*) filter(where ok and state in ('PENDING','MANUAL')) as pending,
            count(*) filter(where ok and state='EXHAUSTED') as exhausted from matches
        ), saved as (
          insert into bulk_retry(preview_id,actor,filters,matched,eligible)
          select cast(${id.toString} as uuid),$actor,cast($filters as jsonb),matched,pending+exhausted from totals
          returning bulk_retry_id,expires_at
        ), frozen as (
          insert into bulk_retry_items(bulk_retry_id,rid,revision,state,service,grp,id)
          select bulk_retry_id,rid,revision,state,service,grp,id from matches cross join saved where ok
        ) select matched,pending,exhausted,expires_at from totals cross join saved"""
        .map { row =>
          val pending   = row.long("pending")
          val exhausted = row.long("exhausted")
          BulkPreview(
            id,
            row.long("matched"),
            pending + exhausted,
            pending,
            exhausted,
            Timestamp.fromInstant(row.timestamp("expires_at").toInstant)
          )
        }
        .single
        .apply()
        .get
    }

  def confirm(id: UUID, action: OperatorAction, size: Int, delay: Int): IO[BulkResult] =
    database.localTx { implicit session =>
      val (status, same, valid) = sql"""select status,
        reason=${action.reason} and batch_size=$size and delay_ms=$delay,
        expires_at > clock_timestamp() and eligible>0 from bulk_retry
        where preview_id=cast(${id.toString} as uuid) and actor=${action.actor} for update"""
        .map(r => (r.string(1), r.booleanOpt(2).contains(true), r.boolean(3)))
        .single
        .apply()
        .getOrElse(throw RecoveryNotFound())
      if status != "PREVIEW" then
        if !same then throw RecoveryConflict()
        BulkResult(id, status)
      else
        if !valid then throw RecoveryConflict()
        sql"""update bulk_retry set status='QUEUED',reason=${action.reason},confirmed_at=now(),
          batch_size=$size,delay_ms=$delay where preview_id=cast(${id.toString} as uuid)""".update.apply()
        BulkSql.enqueue(id, 0L)
        BulkResult(id, "QUEUED")
    }

  private def operationRow(r: WrappedResultSet): BulkOperation =
    BulkOperation(
      UUID.fromString(r.string("preview_id")),
      r.string("status"),
      r.string("actor"),
      r.string("reason"),
      Timestamp.fromInstant(r.timestamp("confirmed_at").toInstant),
      r.long("matched"),
      r.long("eligible"),
      r.long("processed"),
      r.long("accepted"),
      r.int("batch_size"),
      r.int("delay_ms"),
      Json.read[RecoveryFilter](smithy4s.Blob(r.string("filters"))).fold(e => throw e, identity),
      r.long("control_revision")
    )

  def operations(offset: Int): IO[BulkPage] = database.readOnly { implicit session =>
    BulkPage(sql"""select * from bulk_retry where confirmed_at is not null order by confirmed_at desc,bulk_retry_id desc
      limit 25 offset $offset""".map(operationRow).list.apply())
  }

  def operation(id: UUID, offset: Int): IO[BulkDetail] = database.snapshot { implicit session =>
    val op =
      sql"""select * from bulk_retry where preview_id=cast(${id.toString} as uuid) and confirmed_at is not null"""
        .map(operationRow)
        .single
        .apply()
        .getOrElse(throw RecoveryNotFound())
    val items =
      sql"""select i.service,i.grp,i.id,i.outcome from bulk_retry_items i join bulk_retry b using(bulk_retry_id)
      where b.preview_id=cast(${id.toString} as uuid) order by i.rid limit 25 offset $offset"""
        .map { r =>
          val state = r.string("outcome")
          BulkItem(
            r.string(1),
            r.string(2),
            UUID.fromString(r.string(3)),
            if state == "WAITING" && op.status == "CANCELLED" then "CANCELLED" else state
          )
        }
        .list
        .apply()
    BulkDetail(op, items)
  }

  def control(id: UUID, command: String, revision: Long, action: OperatorAction): IO[BulkResult] =
    database.localTx { implicit session =>
      val state = sql"""select status from bulk_retry where preview_id=cast(${id.toString} as uuid)
        and confirmed_at is not null for update""".map(_.string(1)).single.apply().getOrElse(throw RecoveryNotFound())
      val next = (command, state) match
        case ("PAUSE", "PROCESSING" | "QUEUED")             => "PAUSED"
        case ("RESUME", "PAUSED")                           => "QUEUED"
        case ("CANCEL", "PAUSED" | "QUEUED" | "PROCESSING") => "CANCELLED"
        case _                                              => throw RecoveryConflict()
      val nextGeneration =
        sql"""update bulk_retry set status=$next,revision=revision+1,control_revision=control_revision+1
        where preview_id=cast(${id.toString} as uuid) and control_revision=$revision returning revision"""
          .map(_.long(1))
          .single
          .apply()
          .getOrElse(throw RecoveryConflict())
      sql"""insert into bulk_controls(operation_id,command,actor,reason)
        values(cast(${id.toString} as uuid),$command,${action.actor},${action.reason})""".update.apply()
      if next == "QUEUED" then BulkSql.enqueue(id, nextGeneration)
      else sql"delete from bulk_outbox where operation_id=cast(${id.toString} as uuid)".update.apply()
      BulkResult(id, next)
    }

  def letters(offset: Int): IO[DeadLetterPage] = database.readOnly { implicit session =>
    DeadLetterPage(
      sql"""select letter_id,source,reason,status,received_at,replayed_by,replay_reason from dead_letters
        order by received_at desc,letter_id limit 25 offset $offset"""
        .map(r =>
          DeadLetter(
            UUID.fromString(r.string(1)),
            r.string(2),
            r.string(3),
            r.string(4),
            Timestamp.fromInstant(r.timestamp(5).toInstant),
            r.stringOpt(6),
            r.stringOpt(7)
          )
        )
        .list
        .apply()
    )
  }

  def redrive(id: UUID, action: OperatorAction): IO[Unit] = database.localTx { implicit session =>
    val row = sql"""select status,operation_id,generation,body is not null and received_at>now()-interval '24 hours'
      from dead_letters where letter_id=cast(${id.toString} as uuid) for update"""
      .map(r => (r.string(1), r.stringOpt(2), r.longOpt(3), r.boolean(4)))
      .single
      .apply()
      .getOrElse(throw RecoveryNotFound())
    if row._1 != "READY" then throw RecoveryConflict()
    val status = row._2 match
      case Some(operation) =>
        val generation =
          sql"""update bulk_retry set status='QUEUED',revision=revision+1,control_revision=control_revision+1
          where preview_id=cast($operation as uuid) and status='FAILED' and revision=${row._3}
          returning revision""".map(_.long(1)).single.apply().getOrElse(throw RecoveryConflict())
        BulkSql.enqueue(UUID.fromString(operation), generation)
        "REQUEUED"
      case None if row._4 => "QUEUED"
      case _              => throw RecoveryConflict()
    sql"""update dead_letters set status=$status,replayed_by=${action.actor},replay_reason=${action.reason},
      next_send=now() where letter_id=cast(${id.toString} as uuid)""".update.apply()
    ()
  }
