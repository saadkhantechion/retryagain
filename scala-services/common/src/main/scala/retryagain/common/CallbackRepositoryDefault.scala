package retryagain.common

import cats.effect.IO
import retryagain.smithy.api.callback.*
import scalikejdbc.*
import smithy4s.Blob
import smithy4s.Schema
import smithy4s.json.Json

import java.util.UUID
import javax.sql.DataSource

trait CallbackRepositoryDefault extends CallbackRepository:
  lazy val dataSource: DataSource

  private def decode[A: Schema](text: String): A =
    Json.read[A](Blob(text)).fold(error => throw error, identity)

  def createCallback(value: CallbackDefinition): IO[CallbackResult] = IO.blocking {
    val json = Json.writeBlob(value.endpoint).toUTF8String
    DB(dataSource.getConnection).localTx { implicit session =>
      sql"""insert into callbacks(name,endpoint) values (${value.name},cast($json as jsonb))
            returning id"""
        .map(row => CallbackResult(UUID.fromString(row.string("id")), value))
        .single
        .apply()
        .getOrElse(sys.error("Missing callback ID"))
    }
  }

  def findCallback(id: UUID): IO[Option[CallbackResult]] = IO.blocking {
    DB(dataSource.getConnection).readOnly { implicit session =>
      sql"""select name,endpoint from callbacks where id=cast(${id.toString} as uuid)"""
        .map(row =>
          CallbackResult(id, CallbackDefinition(row.string("name"), decode[CallbackEndpoint](row.string("endpoint"))))
        )
        .single
        .apply()
    }
  }

  def updateCallback(id: UUID, value: CallbackDefinition): IO[Option[CallbackResult]] = IO.blocking {
    val json = Json.writeBlob(value.endpoint).toUTF8String
    DB(dataSource.getConnection).localTx { implicit session =>
      sql"""update callbacks set name=${value.name}, endpoint=cast($json as jsonb)
            where id=cast(${id.toString} as uuid) returning id"""
        .map(_ => CallbackResult(id, value))
        .single
        .apply()
    }
  }

  def deleteCallback(id: UUID): IO[Boolean] = IO.blocking {
    DB(dataSource.getConnection).localTx { implicit session =>
      sql"""delete from callbacks where id=cast(${id.toString} as uuid)""".update.apply() == 1
    }
  }
