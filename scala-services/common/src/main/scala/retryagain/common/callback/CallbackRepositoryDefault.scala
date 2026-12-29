package retryagain.common.callback

import retryagain.common.database.RequestDatabase

import cats.effect.IO
import retryagain.smithy.api.callback.*
import scalikejdbc.*
import smithy4s.Blob
import smithy4s.Schema
import smithy4s.json.Json

import java.util.UUID

trait CallbackRepositoryDefault extends CallbackRepository:
  lazy val database: RequestDatabase

  private def decode[A: Schema](text: String): A =
    Json.read[A](Blob(text)).fold(error => throw error, identity)

  def createCallback(value: CallbackDefinition): IO[CallbackResult] = database.localTx { implicit session =>
    val json = Json.writeBlob(value.endpoint).toUTF8String
    sql"""insert into callbacks(name,endpoint) values (${value.name},cast($json as jsonb))
            returning id"""
      .map(row => CallbackResult(UUID.fromString(row.string("id")), value))
      .single
      .apply()
      .getOrElse(sys.error("Missing callback ID"))
  }

  private def readCallback(row: WrappedResultSet): CallbackResult =
    CallbackResult(
      UUID.fromString(row.string("id")),
      CallbackDefinition(row.string("name"), decode[CallbackEndpoint](row.string("endpoint")))
    )

  def findCallback(id: UUID): IO[Option[CallbackResult]] = database.readOnly { implicit session =>
    sql"""select id,name,endpoint from callbacks where id=cast(${id.toString} as uuid)"""
      .map(readCallback)
      .single
      .apply()
  }

  def findAllCallbacks(): IO[List[CallbackResult]] = database.readOnly { implicit session =>
    sql"select id,name,endpoint from callbacks order by name, id".map(readCallback).list.apply()
  }

  def updateCallback(id: UUID, value: CallbackDefinition): IO[Option[CallbackResult]] = database.localTx {
    implicit session =>
      val json = Json.writeBlob(value.endpoint).toUTF8String
      sql"""update callbacks set name=${value.name}, endpoint=cast($json as jsonb)
            where id=cast(${id.toString} as uuid) returning id"""
        .map(_ => CallbackResult(id, value))
        .single
        .apply()
  }

  def deleteCallback(id: UUID): IO[Boolean] = database.localTx { implicit session =>
    sql"""delete from callbacks where id=cast(${id.toString} as uuid)""".update.apply() == 1
  }
