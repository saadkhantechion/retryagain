package retryagain.common.directory

import retryagain.common.database.RequestDatabase

import cats.effect.IO
import retryagain.smithy.api.directory.*
import scalikejdbc.*
import smithy4s.{Blob, Document}
import smithy4s.json.Json
import smithy4s.time.Timestamp

trait DirectoryRepositoryDefault extends DirectoryRepository:
  lazy val database: RequestDatabase

  private def history(condition: SQLSyntax): IO[History] = database.readOnly { implicit session =>
    History(
      sql"""select entity_id,version,recorded_at,definition from configuration_history
        where $condition order by revision_id desc"""
        .map { row =>
          Revision(
            java.util.UUID.fromString(row.string("entity_id")),
            row.int("version"),
            Timestamp.fromInstant(row.timestamp("recorded_at").toInstant),
            Json
              .read[Document](Blob(row.string("definition")))(using smithy4s.Schema.document)
              .fold(e => throw e, identity)
          )
        }
        .list
        .apply()
    )
  }
  def callbacks(id: java.util.UUID): IO[History] =
    history(sqls"kind='callback' and entity_id=cast(${id.toString} as uuid)")
  def policies(service: String, group: String): IO[History] =
    history(sqls"kind='policy' and service=$service and grp=$group")
  private def read(row: WrappedResultSet) = Member(row.string("subject"), row.string("role"), row.boolean("enabled"))
  def users: IO[Directory] = database.readOnly { implicit session =>
    Directory(sql"select subject,role,enabled from app_users order by subject".map(read).list.apply())
  }
  def find(subject: String): IO[Option[Member]] = database.readOnly { implicit session =>
    sql"select subject,role,enabled from app_users where subject=$subject".map(read).single.apply()
  }
  def put(member: Member, actor: String): IO[Member] = database.localTx { implicit session =>
    sql"""insert into app_users(subject,role,enabled,changed_by)
      values(${member.subject},${member.role},${member.enabled},$actor)
      on conflict(subject) do update set role=excluded.role,enabled=excluded.enabled,
      changed_by=excluded.changed_by,changed_at=now()""".update.apply()
    member
  }
