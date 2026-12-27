package cucumber.features

import com.jayway.jsonpath.JsonPath
import cucumber.state.ScenarioState.current
import cucumber.utils.PostgresUtils
import io.cucumber.scala.EN
import io.cucumber.scala.ScalaDsl
import smithy4s.Document.DString

class TenantSteps extends ScalaDsl with EN:
  Then("the tenant schema name is derived from the registered UUID") {
    val response = JsonPath.parse(current.platform.response.body)
    val id       = response.read[String]("$.tenantId")
    val expected = "tenant_" + java.util.UUID.fromString(id).toString.replace("-", "")
    val row      = PostgresUtils.record("tenant")
    assert(row("tenant_id") == DString(id))
    assert(row("schema_name") == DString(expected))
    assert(response.read[String]("$.schemaName") == expected)
  }

  When("I resolve the active tenant for {string}") { (label: String) =>
    import cats.effect.unsafe.implicits.global
    val registry = PlatformSteps.registry()
    current.resolvedTenant = registry.tenantService
      .resolveActive(label)
      .map(t => Option(t.tenantId))
      .recover { case _: retryagain.smithy.api.tenant.TenantNotFound =>
        None
      }
      .unsafeRunSync()
  }

  Then("tenant resolution returns {string}") { (expected: String) =>
    assert(current.resolvedTenant.map(_.toString).getOrElse("missing") == expected)
  }

  Given("the registered lifecycle tenant has been migrated") {
    PostgresUtils.migrator.migrateTenant(PostgresUtils.lifecycleFixture)
  }
