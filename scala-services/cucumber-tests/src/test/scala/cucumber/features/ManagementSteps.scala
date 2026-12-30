package cucumber.features

import cats.effect.unsafe.implicits.global
import com.jayway.jsonpath.JsonPath
import cucumber.state.ScenarioState.current
import cucumber.utils.PostgresUtils
import io.cucumber.scala.EN
import io.cucumber.scala.ScalaDsl
import retryagain.management.ManagementRegistryDefault
import smithy4s.Document.*
import smithy4s.json.Json

class ManagementSteps extends ScalaDsl with EN:
  Given("the follow sql statements") { (statements: String) =>
    PostgresUtils.executeInsert(statements)
  }
  Given("callback/policy/scheduler/recovery/client/archive/user/alert payload as")((json: String) =>
    current.management.request.payload = json
  )
  Given("ManagementService Http Request Method {word}") { (method: String) =>
    current.management.request.method = method.toUpperCase(java.util.Locale.ROOT)
  }
  Given("ManagementService Http Request Url {string}")((url: String) => current.management.request.url = url)
  Given("ManagementService Http Request Header {word} = {string}") { (key: String, value: String) =>
    current.management.request.headers = current.management.request.headers.updated(key, value)
  }
  Given("a bulk retry preview for all matching transactions") { () =>
    val exchange = current.management
    exchange.request.url = "/management/bulk-retries/preview"
    exchange.request.payload = """{"filters":{},"allMatching":true}"""
    ManagementSteps.registry().routes.use(routes => exchange.invoke(routes.orNotFound)).unsafeRunSync()
    assert(exchange.response.status == 200, exchange.response.body)
    val id = JsonPath.parse(exchange.response.body).read[String]("$.previewId")
    current.bulkId = java.util.UUID.fromString(id)
    exchange.request.url = s"/management/bulk-retries/$id/confirm"
    exchange.request.payload = """{"reason":"Service restored"}"""
  }
  Given("the bulk retry was already confirmed") { () =>
    val exchange = current.management
    ManagementSteps.registry().routes.use(routes => exchange.invoke(routes.orNotFound)).unsafeRunSync()
    assert(exchange.response.status == 202, exchange.response.body)
  }
  When("I invoke ManagementService Http Request") {
    val registry = ManagementSteps.registry()

    registry.routes.use(routes => current.management.invoke(routes.orNotFound)).unsafeRunSync()
  }
  Then("I should get ManagementService Http Response StatusCode = {int}") { (expected: Int) =>
    assert(
      current.management.response.status == expected,
      s"Expected $expected, got ${current.management.response.status}: ${current.management.response.body.take(200)}"
    )
  }
  Then("I should get ManagementService Response body")(assert(current.management.response.body.nonEmpty))
  Then("I should get ManagementService Response body {word} is not null") { (key: String) =>
    val fields = Json.readDocument(current.management.response.body) match
      case Right(DObject(values)) => values
      case _                      => throw new AssertionError("Expected a JSON object")
    assert(fields.get(key).exists(_ != DNull), s"Missing or null response field $key")
  }
  Then("I should get ManagementService Response body.jsonpath {string} = {string}") {
    (path: String, expected: String) =>
      val actual = JsonPath.parse(current.management.response.body).read[AnyRef](path)
      assert(actual != null && actual.toString == expected, s"Expected $path = $expected, got $actual")
  }
  Then("{word} table has one record") { (table: String) =>
    assertTableCount(table, 1)
  }
  Then("{word} table has {int} record(s)") { (table: String, expected: Int) =>
    assertTableCount(table, expected)
  }
  private def assertTableCount(table: String, expected: Int): Unit =
    val count = PostgresUtils.count(table)
    assert(count == expected, s"Expected $expected rows in $table, found $count")

  Then("the expiry is exactly 24 hours after the intervention") {
    assert(PostgresUtils.expiryExtended)
  }

  Then("{word} table column {string} = {string}") { (table: String, column: String, expected: String) =>
    val actual = PostgresUtils.field(PostgresUtils.record(table), column).map {
      case DString(value) => value
      case value          => Json.writeDocumentAsBlob(value).toUTF8String
    }
    assert(actual.contains(expected), s"$table.$column expected $expected, found $actual")
  }

  Then("policy {string} in group {string} has scheduler {string}") {
    (service: String, group: String, expected: String) =>
      val actual = PostgresUtils.policyScheduler(service, group).getOrElse("null")
      assert(actual == expected, s"Expected scheduler $expected for $service / $group, got $actual")
  }

  Then("the recovery response excludes customer data") { () =>
    val body = current.management.response.body
    assert(
      List("opaque", "transactionPayload", "billing.example.com", "transactionMetadata").forall(value =>
        !body.contains(value)
      )
    )
  }

  When("two operators concurrently invoke the same ManagementService request") {
    val (routes, exchangeState) = (ManagementSteps.registry().routes, current.management)
    current.concurrentStatuses = routes
      .use { api =>
        val requests = List.fill(2) {
          val exchange = new cucumber.state.HttpExchange
          exchange.request.method = exchangeState.request.method
          exchange.request.headers = exchangeState.request.headers
          exchange.request.url = exchangeState.request.url
          exchange.request.payload = exchangeState.request.payload
          exchange.invoke(api.orNotFound).map(_ => exchange.response.status)
        }
        cats.effect.IO.parSequenceN(2)(requests)
      }
      .unsafeRunSync()
  }

  Then("the two operators receive status codes {int} and {int}") { (first: Int, second: Int) =>
    assert(current.concurrentStatuses.sorted == List(first, second).sorted)
  }

object ManagementSteps:
  def registry(): ManagementRegistryDefault =
    new ManagementRegistryDefault:
      override lazy val connections = new retryagain.transport.CallbackConnectionsDefault:
        override lazy val destinations = CallbackSecuritySteps.config
      override lazy val access     = retryagain.common.access.TestAccess.console(current.cognito)
      override lazy val dataSource = PostgresUtils.dataSource
