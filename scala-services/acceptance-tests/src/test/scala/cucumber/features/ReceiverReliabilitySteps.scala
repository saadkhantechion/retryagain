package cucumber.features

import cats.effect.IO
import cats.effect.std.CountDownLatch
import cats.effect.unsafe.implicits.global
import com.typesafe.config.ConfigFactory
import cucumber.state.HttpExchange
import cucumber.state.ScenarioState.current
import cucumber.utils.PostgresUtils
import io.cucumber.scala.{EN, ScalaDsl}
import retryagain.common.access.TestAccess
import retryagain.common.database.DatabasePool
import scala.concurrent.duration.*

class ReceiverReliabilitySteps extends ScalaDsl with EN:
  private val billing    = "BillingService"
  private val invoices   = "Invoices"
  private val id         = "459d4063-fbae-41d5-96cf-9b70aa90f311"
  private val pending    = 200 -> "PENDING"
  private val resolved   = 200 -> "RESOLVED"
  private val registered = 202 -> "PENDING"

  private def exchange(
      service: String = billing,
      group: String = invoices,
      payload: String = "original",
      success: Boolean = false,
      minute: Int = 0,
      transactionId: String = id
  ): HttpExchange =
    val x      = new HttpExchange
    val status = if success then "SUCCESS" else "FAILED"
    val body   = if success then "" else s""","transactionPayload":"$payload""""
    val sender = if service == billing then "sender" else "other service"
    x.request.method = "POST"
    x.request.url = "/transactions"
    x.request.headers = Map(
      "Authorization" -> TestAccess.header(sender),
      "Content-Type"  -> "application/json; version=1.0",
      "Accept"        -> "text/plain"
    )
    x.request.payload =
      s"""{"contractVersion":"1.0","transactionUUID":"$transactionId","transactionServiceName":"$service",
        "transactionGroupName":"$group","transactionTimestamp":"2026-01-01T10:0${minute}:00Z","transactionStatus":"$status"$body}"""
    x

  // Each batch owns a receiver and pool. Concurrent exchanges share the app but never mutable request state.
  private def submit(requests: List[HttpExchange]): List[(Int, String)] =
    val db = ConfigFactory.load().getConfig("retryagain.ftests.database")
    DatabasePool
      .resource(db)
      .flatMap(ReceiverStepDefinition.app)
      .use { app =>
        CountDownLatch[IO](requests.size).flatMap { start =>
          IO.parSequenceN(requests.size)(requests.map { x =>
            start.release *> start.await *> x.invoke(app).map(_ => x.response.status -> x.response.body)
          })
        }
      }
      .timeout(20.seconds)
      .unsafeRunSync()

  When("the receiver handles the load sample with duplicate submissions") { () =>
    current.receiverResults = LoadProbe.pooled { source =>
      ReceiverStepDefinition.app(source).use { app =>
        LoadProbe.measure("receiver", LoadProbe.rows * 2, LoadProbe.workers) { index =>
          val x = exchange(transactionId = LoadProbe.id(index / 2))
          x.invoke(app).map(_ => (1, x.response.status -> x.response.body))
        }
      }
    }
  }

  Then("each load identity has one registration and one replay") { () =>
    current.receiverResults.grouped(2).foreach(pair => assert(pair.sortBy(_._1) == List(pending, registered), pair))
    assert(PostgresUtils.count("transactions") == LoadProbe.rows)
    PostgresUtils.verifyLoad(LoadProbe.rows, "PENDING", 0)
  }

  private def race(requests: HttpExchange*): Unit =
    current.receiverResults = submit(requests.toList)

  Given("a registered failure for {word} in {word} with payload {word}") {
    (service: String, group: String, payload: String) =>
      assert(submit(List(exchange(service, group, payload))) == List(registered))
  }
  Given("the receiver acknowledged the invoice at minute one") { () =>
    assert(submit(List(exchange(success = true, minute = 1))) == List(resolved))
  }
  When("a fresh receiver replays the {word} invoice message") { (kind: String) =>
    kind match
      case "original" => race(exchange())
      case "changed"  => race(exchange(payload = "changed"))
      case "success"  => race(exchange(success = true, minute = 2))
  }
  When("the receiver accepts simultaneous copies of the invoice failure") { () =>
    current.receiverResults = submit(List.fill(8)(exchange()))
  }
  When("two different invoice failures compete for first registration") { () =>
    race(exchange(), exchange(payload = "changed"))
  }
  When("the receiver races the invoice failure with success") { () =>
    race(exchange(), exchange(success = true, minute = 1))
  }
  When("the receiver races two invoice acknowledgments") { () =>
    race(exchange(success = true, minute = 1), exchange(success = true, minute = 2))
  }
  When("the receiver registers one UUID in three scopes concurrently") { () =>
    race(exchange(), exchange(group = "Refunds", payload = "refund"), exchange(service = "Other", payload = "other"))
  }
  When("the receiver acknowledges the billing invoice") { () =>
    race(exchange(success = true, minute = 1))
  }
  Then("the receiver returns {int} with receipt {word}") { (status: Int, body: String) =>
    assert(current.receiverResults == List(status -> body), current.receiverResults)
  }
  Then("the only receiver response status is {int}") { (status: Int) =>
    assert(current.receiverResults.map(_._1) == List(status))
  }
  Then("one failure is registered and seven are exact replays") { () =>
    assert(current.receiverResults.sorted == (registered :: List.fill(7)(pending)).sorted, current.receiverResults)
  }
  Then("one failure wins and the conflicting payload is rejected") { () =>
    val replies = current.receiverResults
    assert(replies.map(_._1).sorted == List(202, 409), replies)
    val winner = if replies.head == registered then "original" else "changed"
    assert(replies.contains(registered))
    assertState(billing, invoices, "PENDING", winner)
  }
  Then("the registered failure replay and success both return accepted receipts") { () =>
    val replies = current.receiverResults
    assert(replies == List(pending, resolved) || replies == List(resolved, resolved), replies)
  }
  Then("the first failure race preserves the acknowledged outcome") { () =>
    val replies = current.receiverResults
    assert(replies.size == 2 && replies.head == registered, replies)
    if replies.last == resolved then assertState(billing, invoices, "RESOLVED", "original")
    else
      assert(replies.last._1 == 404, replies)
      assertState(billing, invoices, "PENDING", "original")
  }
  Then("both acknowledgments resolve with one winning timestamp") { () =>
    assert(current.receiverResults == List(resolved, resolved))
    val time = PostgresUtils.field(PostgresUtils.record("transactions"), "occurred_at")
    assert(List(1, 2).exists(i => time.contains(smithy4s.Document.DString(s"2026-01-01T10:0${i}:00+00:00"))), time)
  }
  Then("all three scopes register independently") { () =>
    assert(current.receiverResults == List.fill(3)(registered))
  }
  private def assertState(service: String, group: String, state: String, payload: String): Unit =
    val complete = state == "RESOLVED"
    val expected = (if complete then "SUCCESS" else "FAILED", payload, state, if complete then 1L else 0L, !complete)
    val actual   = PostgresUtils.receiverState(service, group, id)
    assert(actual.contains(expected), s"$service/$group expected $expected, got $actual")
  Then("the scoped invoice for {word} in {word} is {word} with payload {word}") {
    (service: String, group: String, state: String, payload: String) =>
      assertState(service, group, state, payload)
  }
