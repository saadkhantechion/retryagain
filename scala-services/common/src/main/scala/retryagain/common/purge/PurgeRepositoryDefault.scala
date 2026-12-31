package retryagain.common.purge

import cats.effect.IO
import retryagain.common.database.RequestDatabase
import retryagain.smithy.api.archive.{ArchiveBusy, ArchiveRun}
import retryagain.smithy.api.purge.*
import retryagain.smithy.api.receiver.StorageFailure
import java.time.Instant
import java.util.UUID
import scalikejdbc.*
import smithy4s.time.Timestamp

object PurgeSelection:
  def eligible(cutoff: SQLSyntax): SQLSyntax =
    sqls"""from archive_entries e join retry_management r using(retry_management_id)
      join transactions t on (t.service,t.grp,t.id)=(r.service,r.grp,r.id)
      where e.purged_at is null and e.archived_at <= $cutoff
        and t.status='SUCCESS' and r.state='RESOLVED'
        and not exists(select 1 from retry_outbox o where o.retry_management_id=r.retry_management_id)
        and not exists(select 1 from retry_attempts a where a.retry_management_id=r.retry_management_id)"""

trait PurgeRepositoryDefault extends PurgeRepository:
  lazy val database: RequestDatabase
  lazy val eventBridge: Boolean

  private def read(row: WrappedResultSet) =
    PurgePolicy(row.int("retention_days"), row.boolean("enabled"), if eventBridge then "EventBridge" else "PostgreSQL",
      row.timestampOpt("next_run").map(t => Timestamp.fromInstant(t.toInstant)))

  def policy: IO[PurgePolicy] = database.readOnly { implicit session =>
    sql"select * from purge_policy".map(read).single.apply().get
  }

  def save(days: Int, enabled: Boolean, actor: String): IO[PurgePolicy] = database.localTx { implicit session =>
    val local = enabled && !eventBridge
    sql"""update purge_policy set retention_days=$days,enabled=$enabled,actor=$actor,revision=gen_random_uuid(),
          next_run=case when $local then now()+interval '168 hours' end returning *""".map(read).single.apply().get
  }

  // A read-only preview binds the caller, policy revision, cutoff and counts for ten minutes.
  private def inspect(actor: String, at: SQLSyntax)(using DBSession): PurgePreview =
    val selection = PurgeSelection.eligible(sqls"p.cutoff")
    sql"""with p as (select revision, $at as issued, $at - retention_days * interval '24 hours' as cutoff
          from purge_policy), candidates as (select e.retry_management_id from p cross join lateral
          (select e.retry_management_id $selection) e),
          totals as (select (select count(*) from candidates) n,
          (select count(*) from archived_attempts join candidates using(retry_management_id)) attempts,
          (select count(*) from archived_outbox join candidates using(retry_management_id)) publications)
          select p.cutoff,n,attempts,publications,
          (extract(epoch from issued)*1000)::bigint || '.' ||
          encode(sha256(convert_to(concat_ws('|',p.revision,$actor,extract(epoch from issued),n,attempts,publications),'UTF8')),'hex') token
          from p cross join totals where issued between now()-interval '10 minutes' and now()"""
      .map(r => PurgePreview(Timestamp.fromInstant(r.timestamp("cutoff").toInstant),r.long("n"),r.long("attempts"),
        r.long("publications"),r.string("token"))).single.apply().getOrElse(throw InvalidPurgeRequest())

  def preview(actor: String): IO[PurgePreview] = database.readOnly { implicit session =>
    inspect(actor, sqls"date_trunc('milliseconds',now())")
  }

  def enqueue(token: String, actor: String): IO[ArchiveRun] = database.localTx { implicit session =>
    val issued = token.takeWhile(_.isDigit).toLongOption.filter(_ => token.matches("[0-9]{13}[.][a-f0-9]{64}"))
      .map(Instant.ofEpochMilli).getOrElse(throw InvalidPurgeRequest())
    val days = sql"select retention_days from purge_policy for update".map(_.int(1)).single.apply().get
    val checked = inspect(actor, sqls"cast($issued as timestamptz)")
    if checked.token != token || checked.eligible == 0 then throw InvalidPurgeRequest()
    val cutoff = checked.cutoff.toInstant
    sql"""insert into archive_runs(operation,origin,actor,cutoff,retention_days)
      values('PURGE','MANUAL',$actor,$cutoff,$days) on conflict do nothing returning *"""
      .map(r => ArchiveRun("PURGE",UUID.fromString(r.string("id")),"MANUAL","QUEUED",
        Timestamp.fromInstant(r.timestamp("requested_at").toInstant),checked.cutoff,0,0,0,Some(days)))
      .single.apply().getOrElse(throw ArchiveBusy())
  }.adaptError {
    case e: InvalidPurgeRequest => e
    case e: ArchiveBusy => e
    case _ => StorageFailure()
  }

  def rejected(id: UUID): IO[Unit] = database.localTx { implicit session =>
    sql"""update archive_runs set status='FAILED',failure='Lambda dispatch failed',finished_at=clock_timestamp()
      where operation='PURGE' and id=cast(${id.toString} as uuid) and status='QUEUED'""".update.apply()
    ()
  }
