package cucumber.utils

import com.typesafe.config.ConfigFactory
import org.postgresql.ds.PGSimpleDataSource
import scalikejdbc.*
import smithy4s.Document
import smithy4s.Document.*
import smithy4s.json.Json

object PostgresUtils:
  lazy val dataSource: javax.sql.DataSource =
    val database = ConfigFactory.load().getConfig("retryagain.ftests.database")
    val ds       = new PGSimpleDataSource()
    ds.setURL(database.getString("url"))
    ds.setUser(database.getString("user"))
    ds.setPassword(database.getString("password"))
    ds

  private def requireTestDatabase()(implicit session: DBSession): Unit =
    val database = sql"select current_database()".map(_.string(1)).single.apply().get
    require(database == "retryagain_ftests", s"Refusing to reset database $database")

  def resetSchema(): Unit =
    DB(dataSource.getConnection).localTx { implicit session =>
      requireTestDatabase()
      sql"drop schema if exists public cascade".execute.apply()
      sql"create schema public".execute.apply()
      ()
    }

  def migrate(): Unit =
    val migrator = new retryagain.migrator.FlywayMigrator:
      override lazy val source = PostgresUtils.dataSource
    migrator.migrate()

  def truncateTables(): Unit =
    DB(dataSource.getConnection).localTx { implicit session =>
      requireTestDatabase()
      sql"""truncate table public.retry_management, public.transactions,
            public.policies, public.callbacks restart identity""".execute.apply()
      ()
    }

  private def table(name: String): SQLSyntax =
    val identifier = name.toLowerCase(java.util.Locale.ROOT) match
      case "callback" => "callbacks"
      case other      => other
    require(identifier.matches("[a-z_][a-z0-9_]*"), "Invalid table name")
    SQLSyntax.createUnsafely("public.\"" + identifier + "\"")

  def count(name: String): Long =
    DB(dataSource.getConnection).readOnly { implicit session =>
      sql"select count(*) from ${table(name)}".map(_.long(1)).single.apply().get
    }

  /** Require exactly one row so assertions cannot accidentally use an arbitrary record. */
  def record(name: String): Map[String, Document] =
    DB(dataSource.getConnection).readOnly { implicit session =>
      val rows = sql"select row_to_json(r)::text from ${table(name)} r limit 2".map(_.string(1)).list.apply()
      require(rows.size == 1, s"Expected one row in $name, found ${rows.size} (limit 2)")
      Json.readDocument(rows.head) match
        case Right(DObject(fields)) => fields
        case _                      => throw new AssertionError(s"Cannot decode $name row")
    }

  def field(row: Map[String, Document], path: String): Option[Document] =
    path.split("[.]", -1).foldLeft(Option[Document](DObject(row))) { (current, key) =>
      current.flatMap {
        case DObject(fields) => fields.get(key)
        case _               => None
      }
    }
