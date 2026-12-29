package retryagain.common.execution

import retryagain.common.database.RequestDatabase
import retryagain.common.policy.RetryTiming

import cats.effect.IO
import retryagain.smithy.api.callback.CallbackEndpoint
import retryagain.smithy.api.policy.RetryInterval
import retryagain.smithy.api.receiver.ExecutionRequest
import scalikejdbc.*
import smithy4s.Blob
import smithy4s.Schema
import smithy4s.json.Json

trait ExecutionRepositoryDefault extends ExecutionRepository:
  lazy val database: RequestDatabase

  private def decode[A: Schema](value: String): A = Json.read[A](Blob(value)).fold(error => throw error, identity)

  def claim(request: ExecutionRequest): IO[Option[Delivery]] =
    database.localTx { implicit session =>
      val owner = request.executionUUID.toString
      val candidate = sql"""select r.retry_management_id from retry_management r
            join retry_outbox o on o.retry_management_id=r.retry_management_id and o.revision=r.revision
            join policies p on p.policy_id=r.policy_id
            join transactions t on (t.service,t.grp,t.id)=(r.service,r.grp,r.id)
            where o.execution_id=cast($owner as uuid) and r.revision=${request.recordVersion}
              and r.service=${request.transactionServiceName.value} and r.grp=${request.transactionGroupName.value}
              and r.id=cast(${request.transactionUUID.toString} as uuid)
              and p.policy_uuid=cast(${request.retryPolicyUUID.toString} as uuid)
              and r.policy_version=${request.retryPolicyVersion} and not p.paused and r.state='QUEUED' and t.status='FAILED'
            for update of r""".map(_.long(1)).single.apply()
      candidate.flatMap { id =>
        val closed = sql"""update retry_management set state=case when expires_at <= statement_timestamp()
            then 'EXPIRED' else 'EXHAUSTED' end,revision=revision+1,updated_at=statement_timestamp()
            where retry_management_id=$id and (expires_at <= statement_timestamp() or attempts>=retry_limit)""".update
          .apply()
        // A queued reference may arrive after closing. Invalidate it before returning to the scheduler.
        val deferred = sql"""update retry_management set state='PENDING',
            due=retry_open_at(statement_timestamp(),calendar_snapshot),revision=revision+1,updated_at=statement_timestamp()
            where retry_management_id=$id and state='QUEUED' and calendar_snapshot is not null
              and retry_open_at(statement_timestamp(),calendar_snapshot)>statement_timestamp()""".update.apply()
        if closed == 1 || deferred == 1 then None
        else
          sql"""update retry_management r set state='EXECUTING',lease_owner=$owner,
              lease_until=statement_timestamp()+interval '60 seconds',updated_at=statement_timestamp()
              from transactions t where r.retry_management_id=$id and (t.service,t.grp,t.id)=(r.service,r.grp,r.id)
               and t.status='FAILED' and (r.expires_at is null or r.expires_at>statement_timestamp())
              returning t.original,t.payload_is_json,r.callback_snapshot,r.interval_snapshot,r.attempts"""
            .map { row =>
              Delivery(
                request,
                decode[CallbackEndpoint](row.string("callback_snapshot")),
                row.string("original"),
                row.boolean("payload_is_json"),
                decode[RetryInterval](row.string("interval_snapshot")),
                row.int("attempts") + 1
              )
            }
            .single
            .apply()
            .map { delivery =>
              sql"""insert into retry_attempts(execution_id,retry_management_id,attempt_number,callback_type,started_at,outcome)
                  select cast($owner as uuid),retry_management_id,${delivery.number},jsonb_object_keys(callback_snapshot),
                    updated_at,'STARTED' from retry_management where retry_management_id=$id""".update.apply()
              delivery
            }
      }
    }

  def complete(delivery: Delivery, result: DeliveryResult): IO[Unit] =
    database.localTx { implicit session =>
      val owner = delivery.request.executionUUID.toString
      val delay = RetryTiming.automaticDelay(delivery.interval, delivery.number)
      // Preserve the observed outcome even when SUCCESS arrived during the callback.
      sql"""update retry_management r set attempts=attempts+1,last_attempt_at=now(),updated_at=now(),
          revision=revision+1,lease_owner=null,lease_until=null,
          state=case when expires_at<=now() then 'EXPIRED' when attempts+1>=retry_limit then 'EXHAUSTED'
            when interval_snapshot->'manual' is not null then 'MANUAL' else 'PENDING' end,
          due=case when attempts+1<retry_limit and (expires_at is null or expires_at>now())
            then retry_open_at(now()+make_interval(secs => $delay),calendar_snapshot) end
          from retry_attempts a where a.execution_id=cast($owner as uuid) and a.retry_management_id=r.retry_management_id
            and a.outcome='STARTED' and r.state='EXECUTING' and r.lease_owner=$owner and r.lease_until>now()
            and r.revision=${delivery.request.recordVersion}""".update.apply()
      sql"""update retry_attempts set outcome=${result.outcome.toString},http_status=${result.httpStatus},completed_at=now()
          where execution_id=cast($owner as uuid) and outcome='STARTED'""".update.apply()
      ()
    }
