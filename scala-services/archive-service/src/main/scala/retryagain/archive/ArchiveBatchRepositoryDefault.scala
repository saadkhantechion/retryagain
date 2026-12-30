package retryagain.archive

import retryagain.common.database.RequestDatabase
import retryagain.common.transaction.ResolvedTransactions

import cats.effect.IO
import scalikejdbc.*
import scala.util.control.NonFatal
import java.util.UUID

trait ArchiveBatchRepositoryDefault extends ArchiveBatchRepository:
  lazy val database: RequestDatabase

  def tick(limit: Int): IO[Unit] = database.localTx { implicit session =>
    require(limit > 0 && limit <= 1000)
    sql"set local lock_timeout = '2s'".execute.apply()
    // Advance only if the due run was accepted. Missed intervals coalesce into one run.
    sql"""with due as (
        select * from archive_schedule where not paused and next_run<=now() for update skip locked
      ), queued as (
        insert into archive_runs(origin,actor,cutoff)
        select 'SCHEDULED',actor,now()-age_days*interval '24 hours' from due
        on conflict do nothing returning id
      )
      update archive_schedule set next_run=now()+every_hours*interval '1 hour'
      where exists(select 1 from queued)""".update.apply()

    process(limit)
    ()
  }

  // Each scheduled instant identifies one occurrence, including redeliveries.
  // A still-active run takes precedence over a new occurrence.
  override def scheduled(occurrence: UUID, ageDays: Int, limit: Int, maxBatches: Int): IO[Unit] =
    execute(occurrence, Some(ageDays), limit, maxBatches)

  override def manual(runId: UUID, limit: Int, maxBatches: Int): IO[Unit] =
    execute(runId, None, limit, maxBatches)

  private def execute(id: UUID, scheduleAge: Option[Int], limit: Int, maxBatches: Int): IO[Unit] =
    def batch(remaining: Int): IO[Unit] =
      database.localTx { implicit session =>
        require(scheduleAge.forall(days => days >= 1 && days <= 36500) && limit > 0 && limit <= 1000 && remaining > 0)
        sql"set local lock_timeout = '2s'".execute.apply()
        if remaining == maxBatches then scheduleAge.foreach { ageDays =>
          sql"""insert into archive_runs(id,origin,actor,cutoff)
                values (cast(${id.toString} as uuid),'SCHEDULED','eventbridge',
                        now()-$ageDays*interval '24 hours') on conflict do nothing""".update.apply()
        }
        val scope = if scheduleAge.isDefined then sqls"true"
                    else sqls"origin='MANUAL' and id=cast(${id.toString} as uuid)"
        process(limit, scope)
      }.flatMap {
        case Left(error) => IO.raiseError(error)
        case Right(true) if remaining > 1 => batch(remaining - 1)
        case _ => IO.unit
      }
    batch(maxBatches)

  private def process(limit: Int, scope: SQLSyntax = sqls"true")(using DBSession): Either[Throwable, Boolean] =
    sql"""select id,cutoff from archive_runs where $scope and status in ('QUEUED','RUNNING')
          for update skip locked"""
      .map(row => (row.string("id"), row.timestamp("cutoff").toInstant))
      .single
      .apply()
      .fold[Either[Throwable, Boolean]](Right(false)) { (id, cutoff) =>
        val job = sqls"cast($id as uuid)"
        sql"savepoint archive_batch".execute.apply()
        try
          val settled = ResolvedTransactions.settledBefore(sqls"$cutoff")
          val selection = sqls"""$settled and not exists (
            select 1 from archive_entries e where e.retry_management_id=r.retry_management_id)"""
          val ids = sql"""select r.retry_management_id $selection
            order by r.updated_at,r.retry_management_id limit $limit for update of r"""
            .map(_.long(1))
            .list
            .apply()
          val (attempts, publications) = move(job, ids)
          val done                     = ids.size < limit
          sql"""update archive_runs set archived=archived+${ids.size}, attempts=attempts+$attempts,
            publications=publications+$publications, status=case when $done then 'COMPLETED' else 'RUNNING' end,
            finished_at=case when $done then clock_timestamp() end where id=$job""".update.apply()
          Right(!done)
        catch
          case NonFatal(error) =>
            sql"rollback to savepoint archive_batch".execute.apply()
            val failure = "Batch rolled back. Retry the archive after checking storage."
            sql"""update archive_runs set status='FAILED',failure=$failure,finished_at=clock_timestamp()
                  where id=$job""".update.apply()
            System.err.println(s"Archive $id rolled back: ${error.getClass.getSimpleName}")
            Left(error)
      }

  private def move(job: SQLSyntax, ids: List[Long])(using DBSession): (Int, Int) =
    if ids.isEmpty then (0, 0)
    else
      val selected = sqls.in(sqls"retry_management_id", ids)
      val entries = sql"""insert into archive_entries(retry_management_id,run_id)
                          select retry_management_id,$job from retry_management where $selected""".update.apply()
      require(entries == ids.size)
      val published = sql"insert into archived_outbox select * from retry_outbox where $selected".update.apply()
      val attempts  = sql"insert into archived_attempts select * from retry_attempts where $selected".update.apply()
      require(sql"delete from retry_attempts where $selected".update.apply() == attempts)
      require(sql"delete from retry_outbox where $selected".update.apply() == published)
      (attempts, published)
