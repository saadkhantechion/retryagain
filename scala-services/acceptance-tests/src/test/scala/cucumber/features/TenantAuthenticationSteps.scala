package cucumber.features

import cats.effect.IO
import cats.effect.unsafe.implicits.global
import com.jayway.jsonpath.JsonPath
import cucumber.state.HttpExchange
import cucumber.state.ScenarioState.current
import cucumber.utils.PostgresUtils
import io.cucumber.scala.{EN, ScalaDsl}
import retryagain.common.TestAccess

class TenantAuthenticationSteps extends ScalaDsl with EN:
  Given("the signed {string} token is for {string}") { (identity: String, label: String) =>
    val claim = label match
      case "absent"    => None
      case "malformed" => Some("0-0-0-0-1")
      case "unknown"   => Some("99999999-9999-9999-9999-999999999999")
      case name        => Some(PostgresUtils.tenants(name).tenantId.toString)
    val header = TestAccess.header(identity, claim)
    List(current.management, current.platform, current.receiver).foreach { exchange =>
      exchange.request.headers = exchange.request.headers.updated("Authorization", header)
    }
  }

  Given("the request has no Host header") {
    List(current.management, current.platform, current.receiver).foreach { exchange =>
      exchange.request.headers = exchange.request.headers - "Host"
    }
  }

  Given("the deployment is dedicated to the default tenant") {
    current.tenantDomain = ""
  }

  When("Acme and Globex concurrently list callbacks through one management route") {
    val registry = ManagementSteps.registry()
    current.tenantResponses = registry.routes
      .use { routes =>
        val app = routes.orNotFound
        val calls = List.fill(4)(List("acme", "globex")).flatten.map { name =>
          val exchange = new HttpExchange
          val id       = PostgresUtils.tenants(name).tenantId.toString
          exchange.request.headers =
            Map("Host" -> (name + ".retryagain.test"), "Authorization" -> TestAccess.header("operator", Some(id)))
          exchange.request.method = "GET"
          exchange.request.url = "/management/callbacks"
          exchange.invoke(app).as(name -> exchange)
        }
        IO.parSequenceN(4)(calls)
      }
      .unsafeRunSync()
  }

  Then("each tenant receives only its own callback") {
    assert(current.tenantResponses.size == 8)
    current.tenantResponses.foreach { case (name, exchange) =>
      assert(exchange.response.status == 200)
      val json = JsonPath.parse(exchange.response.body)
      assert(json.read[Int]("$.callbacks.length()") == 1)
      assert(json.read[String]("$.callbacks[0].callback.name") == name)
    }
  }
