package cucumber.features

import cats.effect.IO
import cats.effect.unsafe.implicits.global
import cucumber.state.ScenarioState.current
import cucumber.utils.PostgresUtils
import io.cucumber.scala.EN
import io.cucumber.scala.ScalaDsl
import retryagain.messaging.ExecutionJson
import retryagain.messaging.ExecutionPublisher
import retryagain.scheduler.SchedulerRegistryDefault
import retryagain.smithy.api.receiver.ExecutionRequest
import smithy4s.Document

import java.io.IOException

class OutboxSteps extends ScalaDsl with EN:
  When("{int} outbox worker(s) attempt publication with {string}") { (workers: Int, mode: String) =>
    val registry = new SchedulerRegistryDefault:
      override lazy val dataSource = PostgresUtils.dataSource
      override lazy val tenant     = current.currentTenant
    val outage = new IOException("Broker unavailable")
    val result = for
      messages <- IO.ref(List.empty[ExecutionRequest])
      publisher = new ExecutionPublisher:
        def publish(request: ExecutionRequest): IO[Unit] =
          if mode == "broker unavailable" then IO.raiseError(outage)
          else
            val bytes = ExecutionJson.encode(request)
            assert(!bytes.toUTF8String.contains("transactionPayload"))
            val decoded = ExecutionJson.decode(bytes).fold(error => throw error, identity)
            messages.update(decoded :: _)
      relay = registry.relay(publisher)
      results  <- IO.parSequenceN(workers)(List.fill(workers)(relay.publishNext.attempt))
      recorded <- messages.get
    yield (recorded, results)
    val (sent, results) = result.unsafeRunSync()
    current.deliveries = sent
    current.acknowledgements = results.count(_ == Right(true))
    results.foreach {
      case Left(error) if error eq outage => current.publicationFailed = true
      case Left(other)                    => throw other
      case _                              => ()
    }
  }

  Then("the broker received the original execution reference once") { () =>
    assert(current.deliveries.size == 1)
    val request = current.deliveries.head
    assert(request.executionUUID.toString == "cd822836-7745-4ce2-b005-667f5b2721ee")
    assert(request.transactionUUID.toString == "459d4063-fbae-41d5-96cf-9b70aa90f311")
    assert(request.transactionServiceName.value == "BillingService")
    assert(request.transactionGroupName.value == "Invoices")
    assert(request.retryPolicyUUID.toString == "55afeca8-2d67-4174-939a-05bafee61cf5")
    assert(request.retryPolicyVersion == 1 && request.recordVersion == 3)
    assert(current.acknowledgements == 1)
    assert(PostgresUtils.record("retry_outbox")("published_at") != Document.DNull)
  }
  Then("the broker received no execution request") { () =>
    assert(current.deliveries.isEmpty && current.acknowledgements == 0)
  }
  Then("the publisher reports a broker outage") { () =>
    assert(current.publicationFailed)
  }

  When("the previous publisher acknowledges its delivery") { () =>
    val registry = new SchedulerRegistryDefault:
      override lazy val dataSource = PostgresUtils.dataSource
      override lazy val tenant     = current.currentTenant
    val previous = retryagain.common.Publication(
      java.util.UUID.randomUUID(),
      current.executionRequest.copy(executionUUID = java.util.UUID.fromString("cd822836-7745-4ce2-b005-667f5b2721ee"))
    )
    current.acknowledgements = if registry.outbox.acknowledge(previous).unsafeRunSync() then 1 else 0
  }

  Then("the old acknowledgment is rejected") { () =>
    assert(current.acknowledgements == 0)
  }
