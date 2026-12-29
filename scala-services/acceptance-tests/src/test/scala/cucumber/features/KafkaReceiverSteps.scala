package cucumber.features

import cats.effect.IO
import cats.effect.unsafe.implicits.global
import cucumber.state.ScenarioState.current
import cucumber.utils.PostgresUtils
import io.cucumber.scala.{EN, ScalaDsl}
import retryagain.common.transaction.FailedTransactionService
import retryagain.contracts.OriginalJson
import retryagain.domain.Receipt
import retryagain.ingress.{IngressRecord, KafkaReceiverRegistryDefault}
import retryagain.messaging.{IngressTopics, IngressWriter}
import retryagain.smithy.api.receiver.{StorageFailure, TransactionEnvelope}
import java.nio.charset.StandardCharsets.UTF_8
import scala.concurrent.duration.*

class KafkaReceiverSteps extends ScalaDsl with EN:
  private def run(kind: String): Unit =
    val registry = new KafkaReceiverRegistryDefault:
      override lazy val dataSource = PostgresUtils.dataSource
      override lazy val retries    = 2
      override lazy val delay      = 0.seconds
      override lazy val topics     = IngressTopics(Map("billing" -> "BillingService", "orders" -> "Orders"), "dead")
      override lazy val writer: IngressWriter = new IngressWriter:
        def send(topic: String, key: String, value: Array[Byte], headers: Map[String, String]): IO[Unit] = IO {
          assert(topic == "dead" && key == "billing:0:42")
          if kind == "DLQ unavailable" then throw new IllegalStateException("offline")
          current.ingressEvents :+= headers("reason")
        }
      override lazy val service: FailedTransactionService = new retryagain.common.transaction.FailedTransactionServiceDefault:
        override lazy val repository = new retryagain.common.transaction.FailedTransactionRepositoryDefault:
          override lazy val database = PostgresUtils.database
        override def submit(e: TransactionEnvelope, body: OriginalJson): IO[Receipt] =
          IO(current.ingressCalls += 1) *> (if kind == "database unavailable" then IO.raiseError(StorageFailure())
                                               else super.submit(e, body))
    val id      = current.transactionId
    val group   = if kind == "unknown policy" then "Unknown" else "Invoices"
    val service = if kind == "wrong service" then "Orders" else "BillingService"
    val key     = if kind == "wrong key" then "other" else s"$service/$group/$id"
    val status  = if kind == "success" then "SUCCESS" else "FAILED"
    val payload =
      if kind == "success" || kind == "missing payload" then ""
      else if kind == "conflict" then ""","transactionPayload":"changed""""
      else ""","transactionPayload":"opaque""""
    val json =
      s"""{"transactionUUID":"$id","contractVersion":"1.0","transactionServiceName":"$service","transactionGroupName":"$group","transactionTimestamp":"2026-12-25T12:00:00Z","transactionStatus":"$status"$payload}"""
    val bytes = kind match
      case "malformed" | "DLQ unavailable" => "{".getBytes(UTF_8)
      case "oversized"                     => new Array[Byte](IngressTopics.maxBytes + 1)
      case "tombstone"                     => null
      case "wrong version"                 => json.replace("\"1.0\"", "\"2.0\"").getBytes(UTF_8)
      case _                               => json.getBytes(UTF_8)
    val record = IngressRecord("billing", 0, 42L, key.getBytes(UTF_8), bytes)
    val commit = IO(current.ingressEvents :+= "commit")
    val result = registry.receiver.process(record, commit).attempt.unsafeRunSync()
    current.ingressFailure = result.left.toOption.map(_.getClass.getSimpleName)

  Given("a registered Kafka failure") {
    run("failure")
    assert(current.ingressEvents == List("commit"))
    current.ingressEvents = Nil
    current.ingressCalls = 0
  }
  When("Kafka receives {string}")((kind: String) => run(kind))
  Then("Kafka records {string}") { (expected: String) =>
    assert(
      current.ingressFailure.isEmpty && current.ingressEvents.mkString(",") == expected,
      s"Expected $expected, got ${current.ingressEvents} ${current.ingressFailure}"
    )
  }
  Then("Kafka leaves the offset uncommitted after {word}") { (error: String) =>
    assert(current.ingressEvents.isEmpty && current.ingressFailure.contains(error))
  }
  Then("Kafka makes {int} submission calls")((n: Int) => assert(current.ingressCalls == n))
