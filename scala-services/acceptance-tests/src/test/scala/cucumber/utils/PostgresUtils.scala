package cucumber.utils

import com.typesafe.config.ConfigFactory
import cats.effect.unsafe.implicits.global
import cucumber.state.ScenarioState.current
import retryagain.domain.TenantContext
import retryagain.common.TenantDatabaseDefault
import java.util.UUID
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

  val tenants = Map(
    "default" -> TenantContext.Default,
    "acme"    -> TenantContext(new UUID(0L, 2L)),
    "globex"  -> TenantContext(new UUID(0L, 3L))
  )
  val lifecycleFixture = TenantContext(UUID.fromString("11111111-1111-1111-1111-111111111111"))
  lazy val database = new TenantDatabaseDefault:
    override lazy val dataSource = PostgresUtils.dataSource
  lazy val migrator = new retryagain.migrator.FlywayMigrator:
    override lazy val source = PostgresUtils.dataSource

  private def transaction[A](operation: DBSession => A): A =
    if current.platformScenario then DB(dataSource.getConnection).localTx(operation)
    else database.localTx(current.currentTenant)(operation).unsafeRunSync()

  private def requireTestDatabase()(implicit session: DBSession): Unit =
    val database = sql"select current_database()".map(_.string(1)).single.apply().get
    require(database == "retryagain_ftests", s"Refusing to reset database $database")

  def resetSchema(): Unit =
    DB(dataSource.getConnection).localTx { implicit session =>
      requireTestDatabase()
      (tenants.values.toList :+ lifecycleFixture).foreach { t =>
        val schema = SQLSyntax.createUnsafely(t.schemaName)
        sql"drop schema if exists $schema cascade".execute.apply()
        ()
      }
      sql"drop schema if exists platform cascade".execute.apply()
      sql"drop schema if exists public cascade".execute.apply()
      sql"create schema public".execute.apply()
      ()
    }

  private def register(fixtures: Map[String, TenantContext], status: String)(using DBSession): Unit =
    fixtures.foreach { case (label, t) =>
      sql"""insert into platform.tenants(tenant_id, tenant_name, subdomain, status)
        values(cast(${t.tenantId.toString} as uuid), $label, $label, $status)""".update.apply()
      ()
    }

  def migrate(): Unit =
    migrator.migrate()
    DB(dataSource.getConnection).localTx { implicit session =>
      requireTestDatabase()
      register(tenants - "default", "PENDING")
    }
    migrator.migrate()

  /** Let PostgreSQL JDBC handle statement boundaries, including semicolons inside quoted values. */
  private def insert(statements: String)(using DBSession): Unit =
    requireTestDatabase()
    require(!statements.isBlank, "Expected SQL fixture statements")
    SQL(statements).execute.apply()
    ()

  def executeInsert(statements: String): Unit =
    transaction(implicit session => insert(statements))

  def insertFor(tenant: TenantContext, statements: String): Unit =
    database.localTx(tenant)(implicit session => insert(statements)).unsafeRunSync()

  def truncateTables(isolation: Boolean): Unit =
    val fixtures = if isolation then tenants else Map("default" -> TenantContext.Default)
    DB(dataSource.getConnection).localTx { implicit session =>
      requireTestDatabase()
      sql"truncate table platform.tenants".execute.apply()
      if !current.platformScenario then register(fixtures, "ACTIVE")
    }
    if !current.platformScenario then
      fixtures.values.foreach { tenant =>
        database
          .localTx(tenant) { implicit session =>
            requireTestDatabase()
            sql"""truncate table archived_attempts, archived_outbox, archive_entries, archive_schedule, archive_runs,
              recovery_audit, retry_attempts, retry_outbox, retry_management, transactions,
              configuration_history, tenant_users, policies, schedulers, callbacks restart identity""".execute.apply()
            ()
          }
          .unsafeRunSync()
      }

  private def table(name: String): SQLSyntax =
    val identifier = name.toLowerCase(java.util.Locale.ROOT) match
      case "transaction" => "transactions"
      case "callback"    => "callbacks"
      case "scheduler"   => "schedulers"
      case "policy"      => "policies"
      case other         => other
    require(identifier.matches("[a-z_][a-z0-9_]*"), "Invalid table name")
    if identifier == "tenant" || identifier == "tenants" then sqls"platform.tenants"
    else SQLSyntax.createUnsafely("\"" + identifier + "\"")

  def policyScheduler(service: String, group: String): Option[String] =
    transaction { implicit session =>
      sql"select scheduler_id from policies where service=$service and grp=$group"
        .map(_.stringOpt(1))
        .single
        .apply()
        .getOrElse(throw new AssertionError(s"Missing policy $service / $group"))
    }

  def countFor(tenant: TenantContext, name: String): Long =
    database
      .readOnly(tenant) { implicit session =>
        sql"select count(*) from ${table(name)}".map(_.long(1)).single.apply().get
      }
      .unsafeRunSync()

  def recordFor(tenant: TenantContext, name: String): Map[String, Document] =
    database.localTx(tenant)(session => singleRecord(name)(using session)).unsafeRunSync()

  def count(name: String): Long =
    transaction { implicit session =>
      sql"select count(*) from ${table(name)}".map(_.long(1)).single.apply().get
    }

  /** Require exactly one row so assertions cannot accidentally use an arbitrary record. */
  def record(name: String): Map[String, Document] =
    transaction(session => singleRecord(name)(using session))

  private def singleRecord(name: String)(using DBSession): Map[String, Document] =
    sql"set local time zone 'UTC'".execute.apply()
    val rows = sql"select row_to_json(r)::text from ${table(name)} r limit 2".map(_.string(1)).list.apply()
    require(rows.size == 1, s"Expected one row in $name, found ${rows.size} (limit 2)")
    Json.readDocument(rows.head) match
      case Right(DObject(fields)) => fields
      case _                      => throw new AssertionError(s"Cannot decode $name row")

  def field(row: Map[String, Document], path: String): Option[Document] =
    path.split("[.]", -1).foldLeft(Option[Document](DObject(row))) { (current, key) =>
      current.flatMap {
        case DObject(fields) => fields.get(key)
        case _               => None
      }
    }

  def completionDelay: Int =
    transaction { implicit session =>
      sql"""select extract(epoch from r.due-a.completed_at)::int
        from retry_management r join retry_attempts a using(retry_management_id)
        where a.started_at<=a.completed_at and r.last_attempt_at=a.completed_at""".map(_.int(1)).single.apply().get
    }
