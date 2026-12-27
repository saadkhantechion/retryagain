package retryagain.common

import cats.effect.IO
import retryagain.domain.Scope
import retryagain.smithy.api.policy.*
import retryagain.smithy.api.receiver.ScopeName
import scalikejdbc.*
import smithy4s.Blob
import smithy4s.Schema
import smithy4s.json.Json

import java.util.UUID

trait PolicyRepositoryDefault extends PolicyRepository:
  lazy val database: RequestDatabase

  private def decode[A: Schema](text: String): A =
    Json.read[A](Blob(text)).fold(error => throw error, identity)

  private def firstDelay(value: PolicyDefinition): Int =
    RetryTiming.delaySeconds(value.retryInterval, 0)

  def createPolicy(value: PolicyDefinition): IO[Option[PolicyResult]] = database.localTx { implicit session =>
    val delay = firstDelay(value)
    val json  = Json.writeBlob(value.retryInterval).toUTF8String
    sql"""insert into policies(service,grp,version,delay_seconds,callback_id,retry_count,retry_interval,retry_expiry_seconds)
        values (${value.transactionServiceName.value},${value.transactionGroupName.value},1,$delay,
                cast(${value.callbackId.toString} as uuid),${value.retryCount},cast($json as jsonb),${value.retryExpirySeconds})
        on conflict(service,grp) do nothing returning version,paused"""
      .map(row => PolicyResult(row.boolean("paused"), row.int("version"), value))
      .single
      .apply()
  }

  private def readPolicy(row: WrappedResultSet): PolicyResult =
    PolicyResult(
      row.boolean("paused"),
      row.int("version"),
      PolicyDefinition(
        ScopeName(row.string("service")),
        ScopeName(row.string("grp")),
        row.int("retry_count"),
        decode[RetryInterval](row.string("retry_interval")),
        UUID.fromString(row.string("callback_id")),
        row.intOpt("retry_expiry_seconds")
      )
    )

  def findPolicy(scope: Scope): IO[Option[PolicyResult]] = database.readOnly { implicit session =>
    sql"""select paused,service,grp,version,retry_count,retry_interval,callback_id,retry_expiry_seconds from policies
            where service=${scope.service} and grp=${scope.group}"""
      .map(readPolicy)
      .single
      .apply()
  }

  def findAllPolicies(): IO[List[PolicyResult]] = database.readOnly { implicit session =>
    sql"""select paused,service,grp,version,retry_count,retry_interval,callback_id,retry_expiry_seconds from policies
            order by service,grp"""
      .map(readPolicy)
      .list
      .apply()
  }

  def updatePolicy(scope: Scope, value: PolicyDefinition): IO[Option[PolicyResult]] = database.localTx {
    implicit session =>
      val json = Json.writeBlob(value.retryInterval).toUTF8String
      sql"""update policies set callback_id=cast(${value.callbackId.toString} as uuid),
            retry_count=${value.retryCount}, retry_interval=cast($json as jsonb),
            retry_expiry_seconds=${value.retryExpirySeconds}, delay_seconds=${firstDelay(value)}, version=case
              when (callback_id, retry_count, retry_interval, retry_expiry_seconds) is distinct from
                   (cast(${value.callbackId.toString} as uuid), ${value.retryCount}, cast($json as jsonb), ${value.retryExpirySeconds})
              then version+1 else version end
            where service=${scope.service} and grp=${scope.group}
            returning version,paused"""
        .map(row => PolicyResult(row.boolean("paused"), row.int("version"), value))
        .single
        .apply()
  }

  def deletePolicy(scope: Scope): IO[Boolean] = database.localTx { implicit session =>
    sql"""delete from policies where service=${scope.service} and grp=${scope.group}""".update.apply() == 1
  }
