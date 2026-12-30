package retryagain.migrator

import com.typesafe.config.Config
import javax.sql.DataSource
import org.postgresql.PGConnection
import scalikejdbc.*
import scala.util.Using

/** Only the dedicated setup task for newly provisioned databases receives owner credentials. */
object DatabaseSetup:
  def initialize(source: DataSource, config: Config): Unit =
    Using.resource(source.getConnection) { connection =>
      DB(connection).localTx { implicit session =>
        sql"select pg_advisory_xact_lock(198144)".execute.apply()
        def create(name: String, statement: SQLSyntax, key: String): Unit =
          if sql"select 1 from pg_roles where rolname = $name".map(_.int(1)).single.apply().isEmpty then
            sql"$statement".execute.apply()
            connection.unwrap(classOf[PGConnection]).alterUserPassword(name, config.getString(key).toCharArray, "scram-sha-256")
        create("ra_app", sqls"create role ra_app login", "app-password")
        create("ra_migrator", sqls"create role ra_migrator login", "migration-password")
        sql"grant create on database retryagain to ra_migrator".execute.apply()
      }
    }

  def grant(source: DataSource): Unit =
    Using.resource(source.getConnection) { connection =>
      DB(connection).localTx { implicit session =>
        sql"grant usage on schema retryagain to ra_app".execute.apply()
        sql"grant select, insert, update, delete on all tables in schema retryagain to ra_app".execute.apply()
        sql"revoke all on table retryagain.flyway_schema_history from ra_app".execute.apply()
        sql"grant usage, select on all sequences in schema retryagain to ra_app".execute.apply()
        sql"revoke update, delete on table retryagain.configuration_history from ra_app".execute.apply()
      }
    }
