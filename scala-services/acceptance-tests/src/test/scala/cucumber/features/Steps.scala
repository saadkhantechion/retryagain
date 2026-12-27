package cucumber.features

import cucumber.state.ScenarioState.current
import io.cucumber.scala.EN
import io.cucumber.scala.ScalaDsl

import java.net.URI
import java.net.http.HttpClient
import java.net.http.HttpRequest
import java.net.http.HttpResponse
import java.time.Duration

class Steps extends ScalaDsl with EN:
  private val client  = HttpClient.newHttpClient()
  private def id      = current.transactionId
  private def time    = current.transactionTimestamp
  private val payload = ""","transactionPayload":{"amount":10}"""
  private def message =
    s"""{"contractVersion":"1.0","transactionServiceName":"BillingService","transactionGroupName":"InvoiceGeneration","transactionUUID":"$id","transactionTimestamp":"$time","transactionStatus":"FAILED"$payload}"""
  private def success = message.replace("FAILED", "SUCCESS")

  private def expect(body: String, code: Int, text: String): Unit =
    val req = HttpRequest
      .newBuilder(URI.create("http://127.0.0.1:8080/transactions"))
      .timeout(Duration.ofSeconds(15))
      .header("Content-Type", "application/json; version=1.0")
      .POST(HttpRequest.BodyPublishers.ofString(body))
      .build()
    val res = client.send(req, HttpResponse.BodyHandlers.ofString())
    assert(res.headers.firstValue("Content-Type").orElse("").startsWith("text/plain"))
    assert(
      res.statusCode == code && res.body == text,
      s"Expected $code $text, received ${res.statusCode} ${res.body.take(120)}"
    )

  Given("a new billing failure")(expect(message, 202, "PENDING"))
  When("the application reports success twice") {
    (1 to 2).foreach(_ => expect(success, 200, "RESOLVED"))
  }
  Then("submitting the failure again returns resolved")(expect(message, 200, "RESOLVED"))
  Then("changing the original payload returns conflict") {
    expect(message.replace(payload, payload.replace("10", "99")), 409, "CONFLICT")
  }
  Then("repeating the original failure returns pending")(expect(message, 200, "PENDING"))
  Then("success without a payload resolves the failure") {
    expect(success.replace(payload, ""), 200, "RESOLVED")
  }
  Then("a message with {} returns invalid") { (problem: String) =>
    val invalid = problem match
      case "missing payload"     => message.replace(payload, "")
      case "null payload"        => message.replace(payload, ""","transactionPayload":null""")
      case "invalid UUID"        => message.replace(id, "bad")
      case "invalid timestamp"   => message.replace(time, "bad")
      case "empty group"         => message.replace("InvoiceGeneration", "")
      case "unsupported version" => message.replaceFirst("1[.]0", "2.0")
      case "unknown status"      => message.replace("FAILED", "DONE")
      case "malformed JSON"      => "{"
    expect(invalid, 400, "INVALID")
  }
  Then("a body larger than one MiB is rejected") {
    expect("x" * (1024 * 1024 + 1), 413, "TOO_LARGE")
  }
  Then("success for an unknown transaction is rejected") {
    expect(success, 404, "UNKNOWN")
  }
  Then("a failure for an unknown group is rejected") {
    expect(message.replace("InvoiceGeneration", "NotRegistered"), 422, "UNKNOWN_POLICY")
  }
  Then("adding an unmodeled sender field returns conflict") {
    expect(message.dropRight(1) + ""","senderExtension":"other"}""", 409, "CONFLICT")
  }
