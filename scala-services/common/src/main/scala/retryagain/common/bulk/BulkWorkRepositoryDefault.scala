package retryagain.common.bulk

import retryagain.common.database.RequestDatabase

import cats.effect.IO
import retryagain.smithy.api.recovery.BulkRetryRequest
import scalikejdbc.*
import java.util.UUID

trait BulkWorkRepositoryDefault extends BulkWorkRepository:
  lazy val database: RequestDatabase

  // Lease notification only. Its generation remains outstanding until a committed batch consumes it.
  def claim: IO[Option[OutgoingBatch]] = database.localTx { implicit session =>
    sql"""update bulk_outbox set next_send=now()+interval '60 seconds'
          where operation_id=(select operation_id from bulk_outbox where next_send<=now() and due<=now()
          order by next_send limit 1 for update skip locked)
          returning operation_id,generation,failed"""
      .map(r => OutgoingBatch(BulkRetryRequest("1.0", UUID.fromString(r.string(1)), r.long(2)), r.boolean(3)))
      .single
      .apply()
  }

  private def active(req: BulkRetryRequest)(using DBSession): Option[(Long, Int, Int)] =
    sql"""select bulk_retry_id,batch_size,delay_ms from bulk_retry b join bulk_outbox o on b.preview_id=o.operation_id
      where preview_id=cast(${req.operationId.toString} as uuid) and revision=${req.generation}
        and o.generation=b.revision and not o.failed and o.due<=clock_timestamp()
        and status in ('QUEUED','PROCESSING') for update of b"""
      .map(r => (r.long(1), r.int(2), r.int(3)))
      .single
      .apply()

  def process(request: BulkRetryRequest): IO[Unit] = database.localTx { implicit session =>
    active(request).foreach { (batch, size, delay) =>
      val (count, scheduled) = sql"""with picked as materialized (
          select * from bulk_retry_items where bulk_retry_id=$batch and outcome='WAITING' order by rid limit $size
        ), locked as (
          select r.retry_management_id from picked i
          join retry_management r on (i.rid,i.revision,i.state)=(r.retry_management_id,r.revision,r.state)
          join transactions t on (t.service,t.grp,t.id)=(r.service,r.grp,r.id)
          join policies p on p.policy_id=r.policy_id
          where ${BulkSql.eligible}
          order by r.retry_management_id for share of p,t skip locked for update of r skip locked
        ), changed as (
          update retry_management r set state='PENDING',due=retry_open_at(statement_timestamp(),r.calendar_snapshot),updated_at=statement_timestamp(),
            retry_limit=r.retry_limit+case when r.state='EXHAUSTED' then 1 else 0 end,revision=r.revision+1
          from locked l where r.retry_management_id=l.retry_management_id
          returning r.retry_management_id,r.service,r.grp,r.id,r.revision
        ), logged as (
          insert into recovery_audit(service,grp,id,revision,action,actor,reason,bulk_retry_id)
          select c.service,c.grp,c.id,c.revision,'REPLAY',b.actor,b.reason,b.bulk_retry_id
          from changed c join bulk_retry b on b.bulk_retry_id=$batch
        ), marked as (
          update bulk_retry_items i set outcome=case when c.id is null then 'SKIPPED' else 'SCHEDULED' end
          from picked a left join changed c on a.rid=c.retry_management_id
          where i.bulk_retry_id=$batch and i.rid=a.rid returning i.outcome
        ) select count(*),count(*) filter(where outcome='SCHEDULED') from marked"""
        .map(r => r.long(1) -> r.long(2))
        .single
        .apply()
        .get
      require(count > 0, "Operation has no pending snapshot items")
      val complete = sql"""update bulk_retry set processed=processed+$count,accepted=accepted+$scheduled,
          revision=revision+1,status=case when processed+$count=eligible then 'COMPLETED' else 'PROCESSING' end
          where bulk_retry_id=$batch returning processed=eligible""".map(_.boolean(1)).single.apply().get
      if complete then
        sql"delete from bulk_outbox where operation_id=cast(${request.operationId.toString} as uuid)".update.apply()
      else BulkSql.enqueue(request.operationId, request.generation + 1, delay)
    }
  }

  def fail(request: BulkRetryRequest): IO[Unit] = database.localTx { implicit session =>
    active(request).foreach { (batch, _, _) =>
      sql"update bulk_retry set status='FAILED',revision=revision+1 where bulk_retry_id=$batch".update.apply()
      BulkSql.enqueue(request.operationId, request.generation + 1, failed = true)
    }
  }

  def remember(source: String, reason: String, batch: Option[BulkRetryRequest], message: Option[Redelivery]): IO[Unit] =
    database.localTx { implicit session =>
      val valid = batch.filter { b =>
        sql"""delete from bulk_outbox where operation_id=cast(${b.operationId.toString} as uuid)
           and generation=${b.generation} and failed""".update.apply() == 1
      }
      val status = if valid.nonEmpty || message.nonEmpty then "READY" else "BLOCKED"
      sql"""insert into dead_letters(source,reason,status,operation_id,generation,topic,record_key,body)
          values($source,$reason,$status,cast(${valid.map(_.operationId.toString)} as uuid),${valid.map(_.generation)},
            ${message.map(_.topic)},${message.map(_.key)},${message.map(_.body)})
          on conflict(source) do nothing""".update.apply()
      ()
    }

  def claimLetter: IO[Option[Redelivery]] = database.localTx { implicit session =>
    sql"""update dead_letters set next_send=now()+interval '60 seconds' where letter_id=(
      select letter_id from dead_letters where status='QUEUED' and next_send<=now()
      and received_at>now()-interval '24 hours' order by next_send limit 1 for update skip locked)
      returning letter_id,topic,record_key,body"""
      .map(r => Redelivery(UUID.fromString(r.string(1)), r.string(2), r.string(3), r.bytes(4)))
      .single
      .apply()
  }

  def published(id: UUID): IO[Unit] = database.localTx { implicit session =>
    sql"""update dead_letters set status='REPUBLISHED',body=null,record_key=null
      where letter_id=cast(${id.toString} as uuid) and status='QUEUED'""".update.apply()
    ()
  }

  def expire: IO[Unit] = database.localTx { implicit session =>
    sql"""update dead_letters set body=null,record_key=null,status='EXPIRED'
      where body is not null and received_at<=now()-interval '24 hours'""".update.apply()
    ()
  }
