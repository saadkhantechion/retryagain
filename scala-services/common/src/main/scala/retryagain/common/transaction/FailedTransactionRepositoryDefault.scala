package retryagain.common.transaction

import retryagain.common.database.RequestDatabase

import cats.effect.IO
import retryagain.domain.*
import scalikejdbc.*

import java.time.Instant

trait FailedTransactionRepositoryDefault extends FailedTransactionRepository:
  lazy val database: RequestDatabase

  def receive(command: Submission): IO[Either[Rejection, Receipt]] = database.localTx { implicit session =>
    command match
      case Submission.Success(key, time)       => resolve(key, time)
      case Submission.Failure(key, time, json) => register(key, time, json)
  }

  private def resolve(key: TransactionKey, time: Instant)(using DBSession): Either[Rejection, Receipt] =
    val TransactionKey(Scope(service, group), id) = key
    val scope = sqls"service=$service and grp=$group and id=cast(${id.toString} as uuid)"
    val updated = sql"""update transactions set status='SUCCESS',
      occurred_at=case when status='SUCCESS' then occurred_at else $time end where $scope""".update.apply()
    if updated == 0 then Left(Rejection.UnknownTransaction)
    else
      // SUCCESS can arrive inside the callback. Count its active attempt before clearing
      // the lease so executor completion only records history and cannot count it twice.
      sql"""update retry_management set state='RESOLVED', due=null, lease_owner=null, lease_until=null,
            attempts=attempts+case when state='EXECUTING' then 1 else 0 end,
            last_attempt_at=case when state='EXECUTING' then now() else last_attempt_at end,
            updated_at=now(), revision=revision+1
            where $scope and state<>'RESOLVED'""".update.apply()
      Right(Receipt.Resolved)

  private def register(key: TransactionKey, time: Instant, json: String)(using DBSession): Either[Rejection, Receipt] =
    val TransactionKey(Scope(service, group), id) = key
    val uuid                                      = sqls"cast(${id.toString} as uuid)"
    val scope                                     = sqls"service=$service and grp=$group"
    // PostgreSQL json preserves the source text of native JSON payloads.
    val inserted =
      sql"""insert into transactions(service,grp,id,original,payload_is_json,original_context,occurred_at,status)
      select service,grp,$uuid,body ->> 'transactionPayload',
             json_typeof(body -> 'transactionPayload') <> 'string',
             body::jsonb - 'transactionPayload',$time,'FAILED'
      from policies cross join (select cast($json as json) as body) input
      where $scope on conflict do nothing""".update.apply()
    if inserted == 1 then
      val added =
        sql"""insert into retry_management(service,grp,id,policy_id,policy_version,retry_limit,state,due,expires_at,interval_snapshot,calendar_snapshot,callback_snapshot,callback_id_snapshot,callback_version)
        select service,grp,$uuid,policy_id,version,retry_count,case when delay_seconds is null then 'MANUAL' else 'PENDING' end,
               retry_open_at(now()+delay_seconds*interval '1 second',business_calendar),now()+retry_expiry_seconds*interval '1 second',
               retry_interval,business_calendar,c.endpoint,c.id,c.callback_version
        from policies p join callbacks c on c.id=p.callback_id where $scope returning state"""
          .map(_.string("state"))
          .single
          .apply()
          .getOrElse(sys.error("Missing policy"))
      Right(if added == "MANUAL" then Receipt.Manual else Receipt.Registered)
    else
      sql"""select (t.redacted_at is not null or (t.original_context = (body - 'transactionPayload') and
          (case when t.payload_is_json then t.original::jsonb else to_jsonb(t.original) end)
            = (body -> 'transactionPayload'))) as identical,m.state from transactions t
        join retry_management m using(service,grp,id)
        cross join (select cast($json as jsonb) as body) input where $scope and id=$uuid"""
        .map(row => (row.boolean("identical"), row.string("state")))
        .single
        .apply() match
        case None                => Left(Rejection.UnknownPolicy)
        case Some((false, _))    => Left(Rejection.Conflict)
        case Some((true, state)) => Right(Receipt.Existing(state))
