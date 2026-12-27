package cucumber.features

import cats.effect.unsafe.implicits.global
import com.jayway.jsonpath.JsonPath
import cucumber.state.ScenarioState.current
import cucumber.utils.PostgresUtils
import io.cucumber.scala.{EN, ScalaDsl}
import retryagain.platform.PlatformRegistryDefault
import smithy4s.Document.*
import smithy4s.json.Json

class PlatformSteps extends ScalaDsl with EN:
  Given("tenant payload as")((json: String) => current.platform.request.payload = json)
  Given("PlatformService Http Request Method {word}") { (method: String) =>
    current.platform.request.method = method.toUpperCase(java.util.Locale.ROOT)
  }
  Given("PlatformService Http Request Url {string}")((url: String) => current.platform.request.url = url)
  Given("PlatformService Http Request Header {word} = {string}") { (key: String, value: String) =>
    current.platform.request.headers = current.platform.request.headers.updated(key, value)
  }
  When("I invoke PlatformService Http Request") {
    val registry = PlatformSteps.registry()

    registry.routes.use(routes => current.platform.invoke(routes.orNotFound)).unsafeRunSync()
  }
  Then("I should get PlatformService Http Response StatusCode = {int}") { (expected: Int) =>
    assert(
      current.platform.response.status == expected,
      s"Expected $expected, got ${current.platform.response.status}: ${current.platform.response.body.take(200)}"
    )
  }
  Then("I should get PlatformService Response body")(assert(current.platform.response.body.nonEmpty))
  Then("I should get PlatformService Response body {word} is not null") { (key: String) =>
    val fields = Json.readDocument(current.platform.response.body) match
      case Right(DObject(values)) => values
      case _                      => throw new AssertionError("Expected a JSON object")
    assert(fields.get(key).exists(_ != DNull), s"Missing or null response field $key")
  }
  Then("I should get PlatformService Response body.jsonpath {string} = {string}") { (path: String, expected: String) =>
    val actual = JsonPath.parse(current.platform.response.body).read[AnyRef](path)
    assert(actual != null && actual.toString == expected, s"Expected $path = $expected, got $actual")
  }
object PlatformSteps:
  def registry(): PlatformRegistryDefault =
    new PlatformRegistryDefault:
      override lazy val access       = retryagain.common.TestAccess.console(current.cognito,platform=true)
      override lazy val dataSource   = PostgresUtils.dataSource
      override lazy val tenantDomain = current.tenantDomain
