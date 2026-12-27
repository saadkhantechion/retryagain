package cucumber.features

import cats.effect.IO
import cats.effect.unsafe.implicits.global
import com.typesafe.config.ConfigFactory
import cucumber.state.ScenarioState.current
import cucumber.utils.PostgresUtils
import io.cucumber.scala.{EN, ScalaDsl}
import retryagain.common.{DatabasePool, TenantDatabaseDefault, TenantUnavailable}
import retryagain.domain.TenantContext
import scalikejdbc.*
import smithy4s.Document.DString

final private case class Rollback(pid: Int) extends RuntimeException

class TenantIsolationSteps extends ScalaDsl with EN:
  Given("the current tenant is {string}") { (label: String) =>
    current.currentTenant = PostgresUtils.tenants(label)
    val id = Some(current.currentTenant.tenantId.toString)
    List(current.management -> "operator", current.receiver -> "sender").foreach { case (exchange, identity) =>
      exchange.request.headers = exchange.request.headers ++ Map(
        "Host"          -> (label + ".retryagain.test"),
        "Authorization" -> retryagain.common.TestAccess.header(identity, id)
      )
    }
  }

  Given("the selected tenant has UUID {string}") { (id: String) =>
    current.currentTenant = TenantContext(java.util.UUID.fromString(id))
  }

  Given("the selected tenant is suspended") {
    val id = current.currentTenant.tenantId.toString
    PostgresUtils.executeInsert(s"update platform.tenants set status='SUSPENDED' where tenant_id='$id'")
  }

  When("I request a business session for the selected tenant") {
    current.tenantDenied = PostgresUtils.database
      .readOnly(current.currentTenant)(_ => false)
      .recover { case _: TenantUnavailable => true }
      .unsafeRunSync()
  }

  Then("the database refuses the tenant session")(assert(current.tenantDenied))

  When("I inspect the current business schema") {
    current.observedSchema = Some(
      PostgresUtils.database
        .readOnly(current.currentTenant) { implicit session =>
          sql"select current_schema()".map(_.string(1)).single.apply().get
        }
        .unsafeRunSync()
    )
  }

  Then("the active schema belongs to {string}") { (label: String) =>
    assert(current.observedSchema.contains(PostgresUtils.tenants(label).schemaName))
  }

  Then("tenant {string} has {int} records in {word}") { (label: String, count: Int, table: String) =>
    assert(PostgresUtils.countFor(PostgresUtils.tenants(label), table) == count)
  }

  Then("tenant {string} has {word} column {string} equal to {string}") {
    (label: String, table: String, column: String, value: String) =>
      val row = PostgresUtils.recordFor(PostgresUtils.tenants(label), table)
      assert(PostgresUtils.field(row, column).exists {
        case DString(s) => s == value
        case other      => smithy4s.json.Json.writeDocumentAsBlob(other).toUTF8String == value
      })
  }

  When("I migrate the selected tenant again") {
    PostgresUtils.migrator.migrateTenant(current.currentTenant)
  }

  When("one pooled connection is reused by Globex after Acme {word}") { (outcome: String) =>
    val config = ConfigFactory
      .parseString("max-pool-size=1")
      .withFallback(ConfigFactory.load().getConfig("retryagain.ftests.database"))
    val acme   = PostgresUtils.tenants("acme")
    val globex = PostgresUtils.tenants("globex")
    current.connectionReset = DatabasePool
      .resource(config)
      .use { pool =>
        val db = new TenantDatabaseDefault:
          override lazy val dataSource = pool
        def baseline = IO.blocking {
          DB(pool.getConnection).readOnly { implicit session =>
            sql"select pg_backend_pid(), current_setting('search_path')"
              .map(r => (r.int(1), r.string(2)))
              .single
              .apply()
              .get
          }
        }
        for
          before <- baseline
          first <- db
            .localTx(acme) { implicit session =>
              val pid = sql"select pg_backend_pid()".map(_.int(1)).single.apply().get
              sql"insert into schedulers(name) values ('Acme only')".update.apply()
              if outcome == "rolls-back" then throw Rollback(pid)
              pid
            }
            .recover { case Rollback(pid) => pid }
          between <- baseline
          second <- db.readOnly(globex) { implicit session =>
            sql"""select pg_backend_pid(),current_schema(),current_setting('transaction_read_only'),
                       (select count(*) from schedulers)"""
              .map(r => (r.int(1), r.string(2), r.string(3), r.int(4)))
              .single
              .apply()
              .get
          }
          after <- baseline
        yield first == before._1 && before == between && between == after && second == (first, globex.schemaName, "on", 0)
      }
      .unsafeRunSync()
  }

  Then("the same backend restores its search path and isolates the next read") {
    assert(current.connectionReset)
  }

  When("the standalone migrator processes all registered tenants") {
    PostgresUtils.migrator.migrate()
  }

  Then("the default tenant remains suspended") {
    val registry = new retryagain.common.TenantRepositoryDefault:
      override lazy val dataSource = PostgresUtils.dataSource
    val result = registry.find(TenantContext.Default.tenantId).unsafeRunSync()
    assert(result.exists(_.status == retryagain.smithy.api.tenant.TenantStatus.SUSPENDED))
  }
