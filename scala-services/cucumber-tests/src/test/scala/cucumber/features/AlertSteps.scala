package cucumber.features

import cats.effect.IO
import cats.effect.unsafe.implicits.global
import cucumber.state.ScenarioState.current
import io.cucumber.scala.{EN, ScalaDsl}
import java.time.Instant
import retryagain.common.alert.AlertWorker

class AlertSteps extends ScalaDsl with EN:
  private val baseline                     = Instant.parse("2026-01-01T10:00:00Z")
  private def repository                   = ManagementSteps.registry().alertRepository
  private def evaluate(seconds: Int): Unit = repository.evaluate(baseline.plusSeconds(seconds.toLong)).unsafeRunSync()
  Given("the alert evaluator already ran at second {int}")((seconds: Int) => evaluate(seconds))
  When("the alert evaluator runs at second {int}")((seconds: Int) => evaluate(seconds))
  When("two alert evaluators run concurrently") {
    IO.parSequenceN(2)(List.fill(2)(repository.evaluate(baseline))).void.unsafeRunSync()
  }
  private def dispatch(seconds: Int, result: String): Unit =
    val worker = new AlertWorker(
      repository,
      dispatch =>
        IO {
          current.alertCalls = dispatch.event.message.eventId :: current.alertCalls
          result match
            case "exception" => throw new IllegalStateException("transport unavailable")
            case "success"   => true
            case "failure"   => false
        }
    )
    worker.dispatchOne(baseline.plusSeconds(seconds.toLong)).unsafeRunSync()
    ()
  Given("the alert transport previously returned {word} at second {int}") { (result: String, seconds: Int) =>
    dispatch(seconds, result)
  }
  When("the alert transport returns {word} at second {int}") { (result: String, seconds: Int) =>
    dispatch(seconds, result)
  }
  Then("the alert transport received {int} calls for one event") { (count: Int) =>
    assert(current.alertCalls.size == count && current.alertCalls.distinct.size == 1)
  }
  Then("the alert history excludes payloads and destinations") {
    val body = current.management.response.body
    assert(!List("opaque", "billing.example.com", "transactionPayload", "trace-42", "endpoint").exists(body.contains))
  }

  Given("an alert worker crashed after claiming the notification") {
    val item = repository.claim(baseline).unsafeRunSync().get
    current.alertCalls = List(item.event.message.eventId)
  }
  Then("the most recent alert is {word} for the {word} destination") { (kind: String, target: String) =>
    val events = repository.history().unsafeRunSync()
    val expected =
      if target == "primary" then "d5954046-3fbc-4b1b-8e8b-3599dd505632" else "bb994046-3fbc-4b1b-8e8b-3599dd505633"
    assert(events.head.message.kind == kind && events.head.destinationId.toString == expected)
  }
  Then("a fresh incident was opened after recovery") {
    val events = repository.history().unsafeRunSync()
    assert(events.map(_.message.kind) == List("OPEN", "RECOVERED", "OPEN"))
    assert(events.head.message.incidentId != events.last.message.incidentId)
  }
