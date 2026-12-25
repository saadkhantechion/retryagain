package retryagain.persistence

import retryagain.domain.*
import scalikejdbc.*

import java.time.Instant
import javax.sql.DataSource

trait PostgresTransactionRepository extends TransactionRepository:
  lazy val dataSource: DataSource

  def receive(command: Submission): Either[Rejection, Receipt] =
    DB(dataSource.getConnection).localTx { implicit session =>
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
      sql"""update retry_management set state='RESOLVED', due=null, revision=revision+1
            where $scope and state<>'RESOLVED'""".update.apply()
      Right(Receipt.Resolved)

  private def register(key: TransactionKey, time: Instant, json: String)(using DBSession): Either[Rejection, Receipt] =
    val TransactionKey(Scope(service, group), id) = key
    val uuid                                      = sqls"cast(${id.toString} as uuid)"
    val scope                                     = sqls"service=$service and grp=$group"
    val inserted = sql"""insert into transactions(service,grp,id,original,occurred_at,status)
      select service,grp,$uuid,cast($json as jsonb),$time,'FAILED' from policies
      where $scope on conflict do nothing""".update.apply()
    if inserted == 1 then
      val added = sql"""insert into retry_management(service,grp,id,policy_version,state,due)
        select service,grp,$uuid,version,'PENDING',now()+delay_seconds*interval '1 second'
        from policies where $scope""".update.apply()
      require(added == 1)
      Right(Receipt.Registered)
    else
      sql"""select t.original=cast($json as jsonb) as identical,m.state from transactions t
        join retry_management m using(service,grp,id) where $scope and id=$uuid"""
        .map(row => (row.boolean("identical"), row.string("state")))
        .single
        .apply() match
        case None                => Left(Rejection.UnknownPolicy)
        case Some((false, _))    => Left(Rejection.Conflict)
        case Some((true, state)) => Right(Receipt.Existing(state))
