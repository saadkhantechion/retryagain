package retryagain.common

import cats.effect.IO
import retryagain.api.ScopeName
import retryagain.smithy.api.policy.*
import retryagain.domain.Scope
import java.util.UUID
import javax.sql.DataSource
import scalikejdbc.*
import smithy4s.{Blob, Schema}
import smithy4s.json.Json

trait PolicyRepositoryDefault extends PolicyRepository:
  lazy val dataSource: DataSource

  private def decode[A: Schema](text: String): A =
    Json.read[A](Blob(text)).fold(error => throw error, identity)

  private def firstDelay(value: PolicyDefinition): Int =
    value.retryInterval match
      case RetryInterval.FixedCase(v) => v.intervalSeconds
      case RetryInterval.BackoffCase(v) => v.initialDelaySeconds

  def createPolicy(value: PolicyDefinition): IO[Option[PolicyResult]] = IO.blocking {
    val delay = firstDelay(value)
    val json = Json.writeBlob(value.retryInterval).toUTF8String
    DB(dataSource.getConnection).localTx { implicit session =>
      sql"""insert into policies(service,grp,version,delay_seconds,callback_id,retry_count,retry_interval)
        values (${value.transactionServiceName.value},${value.transactionGroupName.value},1,$delay,
                cast(${value.callbackId.toString} as uuid),${value.retryCount},cast($json as jsonb))
        on conflict(service,grp) do update set callback_id=excluded.callback_id,
          retry_count=excluded.retry_count,retry_interval=excluded.retry_interval,
          delay_seconds=excluded.delay_seconds,version=policies.version+1
        where policies.callback_id is null returning version"""
        .map(row => PolicyResult(row.int("version"),value)).single.apply()
    }
  }

  def findPolicy(scope: Scope): IO[Option[PolicyResult]] = IO.blocking {
    DB(dataSource.getConnection).readOnly { implicit session =>
      sql"""select version,retry_count,retry_interval,callback_id from policies
            where service=${scope.service} and grp=${scope.group} and callback_id is not null"""
        .map(row => PolicyResult(row.int("version"), PolicyDefinition(
          ScopeName(scope.service), ScopeName(scope.group), row.int("retry_count"),
          decode[RetryInterval](row.string("retry_interval")), UUID.fromString(row.string("callback_id")))))
        .single.apply()
    }
  }

  def updatePolicy(scope: Scope, value: PolicyDefinition): IO[Option[PolicyResult]] = IO.blocking {
    val json = Json.writeBlob(value.retryInterval).toUTF8String
    DB(dataSource.getConnection).localTx { implicit session =>
      sql"""update policies set callback_id=cast(${value.callbackId.toString} as uuid),
            retry_count=${value.retryCount}, retry_interval=cast($json as jsonb),
            delay_seconds=${firstDelay(value)}, version=case
              when (callback_id, retry_count, retry_interval) is distinct from
                   (cast(${value.callbackId.toString} as uuid), ${value.retryCount}, cast($json as jsonb))
              then version+1 else version end
            where service=${scope.service} and grp=${scope.group} and callback_id is not null
            returning version"""
        .map(row => PolicyResult(row.int("version"), value)).single.apply()
    }
  }

  def deletePolicy(scope: Scope): IO[Boolean] = IO.blocking {
    DB(dataSource.getConnection).localTx { implicit session =>
      sql"""delete from policies where service=${scope.service} and grp=${scope.group}
            and callback_id is not null""".update.apply() == 1
    }
  }
