package cucumber.features

import cats.effect.IO
import cats.effect.unsafe.implicits.global
import cucumber.utils.PostgresUtils
import io.cucumber.scala.EN
import io.cucumber.scala.ScalaDsl
import io.cucumber.scala.Scenario
import org.http4s.Header
import org.http4s.Method
import org.http4s.Request
import org.http4s.Uri
import org.typelevel.ci.CIString
import retryagain.management.RegistryDefault as RegistryServiceDefault
import smithy4s.Document.*
import smithy4s.json.Json

class ManagementSteps extends ScalaDsl with EN:
  Before { (scenario: Scenario) =>
    println(s"Before Scenario : ${scenario.getName}")
    PostgresUtils.truncateTables()
  }

  // Cucumber creates a new glue instance for each scenario.
  private object request:
    var method  = ""
    var url     = ""
    var headers = Map.empty[String, String]
    var payload = ""

  private object response:
    var status  = 0
    var headers = Map.empty[String, List[String]]
    var body    = ""

  Given("callback payload as")((json: String) => request.payload = json)
  Given("ManagementService Http Request Method {word}") { (method: String) =>
    request.method = method.toUpperCase(java.util.Locale.ROOT)
  }
  Given("ManagementService Http Request Url {string}")((url: String) => request.url = url)
  Given("ManagementService Http Request Header {word} = {string}") { (key: String, value: String) =>
    request.headers = request.headers.updated(key, value)
  }
  When("I invoke ManagementService Http Request") {
    val registry = new RegistryServiceDefault:
      override lazy val dataSource = PostgresUtils.dataSource

    val req = Request[IO](
      method = Method.fromString(request.method).fold(throw _, identity),
      uri = Uri.unsafeFromString(request.url)
    ).withEntity(request.payload)
    val httpRequest = request.headers.foldLeft(req) { case (current, (name, value)) =>
      current.putHeaders(Header.Raw(CIString(name), value))
    }

    registry.routes
      .use { routes =>
        routes.orNotFound(httpRequest).flatMap { result =>
          result.as[String].map { body =>
            response.status = result.status.code
            response.headers = result.headers.headers.groupMap(_.name.toString)(_.value)
            response.body = body
          }
        }
      }
      .unsafeRunSync()
  }
  Then("I should get ManagementService Http Response StatusCode = {int}") { (expected: Int) =>
    assert(response.status == expected, s"Expected $expected, got ${response.status}: ${response.body.take(200)}")
  }
  Then("I should get ManagementService Response body")(assert(response.body.nonEmpty))
  Then("I should get ManagementService Response body {word} is not null") { (key: String) =>
    val fields = Json.readDocument(response.body) match
      case Right(DObject(values)) => values
      case _                      => throw new AssertionError("Expected a JSON object")
    assert(fields.get(key).exists(_ != DNull), s"Missing or null response field $key")
  }
  Then("{word} table has one record") { (table: String) =>
    val count = PostgresUtils.count(table)
    assert(count == 1L, s"Expected one row in $table, found $count")
  }
  Then("{word} table column {string} = {string}") { (table: String, column: String, expected: String) =>
    val actual = PostgresUtils.field(PostgresUtils.record(table), column).map {
      case DString(value) => value
      case value          => Json.writeDocumentAsBlob(value).toUTF8String
    }
    assert(actual.contains(expected), s"$table.$column expected $expected, found $actual")
  }
