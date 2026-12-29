package retryagain.common.bulk

import scalikejdbc.*

private[common] object BulkSql:
  val eligible = sqls"""t.status='FAILED' and not p.paused
      and (r.expires_at is null or r.expires_at > statement_timestamp())
      and r.callback_snapshot is not null and r.interval_snapshot is not null
      and ((r.state in ('PENDING','MANUAL') and r.attempts < r.retry_limit)
        or (r.state='EXHAUSTED' and r.retry_limit < 2147483647))"""
  def enqueue(id: java.util.UUID, generation: Long, delay: Int = 0, failed: Boolean = false)(using DBSession): Unit =
    sql"""insert into bulk_outbox(operation_id,generation,due,next_send,failed)
        values(cast(${id.toString} as uuid),$generation,clock_timestamp()+$delay*interval '1 millisecond',
               clock_timestamp()+$delay*interval '1 millisecond',$failed)
        on conflict(operation_id) do update set generation=excluded.generation,due=excluded.due,
          next_send=excluded.next_send,failed=excluded.failed""".update.apply()
    ()
