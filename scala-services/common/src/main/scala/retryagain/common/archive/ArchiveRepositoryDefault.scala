package retryagain.common.archive

import retryagain.common.database.RequestDatabase

import cats.effect.IO
import retryagain.smithy.api.archive.*
import scalikejdbc.*
import smithy4s.time.Timestamp
import java.util.UUID

private object ArchiveSelection:
  def eligible(cutoff: SQLSyntax): SQLSyntax =
    sqls"""from retry_management r join transactions t using(service,grp,id)
        where t.status='SUCCESS' and r.state='RESOLVED' and r.updated_at <= $cutoff
        and not exists (select 1 from archive_entries e where e.retry_management_id=r.retry_management_id)
        and not exists (select 1 from retry_outbox o where o.retry_management_id=r.retry_management_id
                         and o.published_at is null)
        and not exists (select 1 from retry_attempts a where a.retry_management_id=r.retry_management_id
                         and a.completed_at is null)"""

trait ArchiveRepositoryDefault extends ArchiveRepository:
  lazy val database: RequestDatabase

  private def readSchedule(r: WrappedResultSet) =
    ArchiveSchedule(r.int("age_days"), r.int("every_hours"), Timestamp.fromInstant(r.timestamp("next_run").toInstant))

  private def readRun(r: WrappedResultSet) =
    ArchiveRun(
      UUID.fromString(r.string("id")),
      r.string("origin"),
      r.string("status"),
      Timestamp.fromInstant(r.timestamp("requested_at").toInstant),
      Timestamp.fromInstant(r.timestamp("cutoff").toInstant),
      r.long("archived"),
      r.long("attempts"),
      r.long("publications"),
      r.timestampOpt("finished_at").map(t => Timestamp.fromInstant(t.toInstant)),
      r.stringOpt("failure")
    )

  def status: IO[ArchiveStatus] = database.snapshot { implicit session =>
    val schedule = sql"select * from archive_schedule".map(readSchedule).single.apply()
    val runs = sql"""select * from archive_runs order by (finished_at is null) desc, requested_at desc limit 20"""
      .map(readRun)
      .list
      .apply()
    ArchiveStatus(runs, schedule)
  }

  def preview(days: Int): IO[ArchivePreview] = database.readOnly { implicit session =>
    val cutoff    = sqls"now() - $days * interval '24 hours'"
    val selection = ArchiveSelection.eligible(cutoff)
    sql"select $cutoff as cutoff,(select count(*) $selection) as eligible"
      .map(r => ArchivePreview(Timestamp.fromInstant(r.timestamp("cutoff").toInstant), r.long("eligible")))
      .single
      .apply()
      .get
  }

  def enqueue(days: Int, actor: String): IO[Option[ArchiveRun]] = database.localTx { implicit session =>
    sql"""insert into archive_runs(origin,actor,cutoff)
      values ('MANUAL',$actor,now() - $days * interval '24 hours') on conflict do nothing returning *"""
      .map(readRun)
      .single
      .apply()
  }

  def schedule(days: Int, hours: Int, actor: String): IO[ArchiveSchedule] = database.localTx { implicit session =>
    sql"""insert into archive_schedule(age_days,every_hours,next_run,actor)
        values ($days,$hours,now() + $hours * interval '1 hour',$actor)
        on conflict(singleton) do update set age_days=excluded.age_days,every_hours=excluded.every_hours,
          next_run=case when archive_schedule.every_hours=excluded.every_hours then archive_schedule.next_run
                        else excluded.next_run end,actor=excluded.actor returning *"""
      .map(readSchedule)
      .single
      .apply()
      .get
  }

  def disable: IO[Unit] = database.localTx { implicit session =>
    sql"delete from archive_schedule".update.apply()
    ()
  }
