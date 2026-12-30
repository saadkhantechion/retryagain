package cucumber.features

import cats.effect.IO
import cats.effect.unsafe.implicits.global
import cucumber.state.ScenarioState.current
import cucumber.utils.PostgresUtils
import io.cucumber.scala.EN
import io.cucumber.scala.ScalaDsl
import retryagain.common.execution.{Delivery, DeliveryOutcome, DeliveryResult}
import retryagain.executor.CallbackClient
import retryagain.executor.ExecutorRegistryDefault
import retryagain.smithy.api.receiver.ExecutionRequest
import retryagain.smithy.api.receiver.ScopeName

import java.util.UUID

class ExecutorSteps extends ScalaDsl with EN:
  When("{int} executor(s) receive(s) the reference with {string}") { (workers: Int, mode: String) =>
    val original = ExecutionRequest(
      UUID.fromString("cd822836-7745-4ce2-b005-667f5b2721ee"),
      UUID.fromString("459d4063-fbae-41d5-96cf-9b70aa90f311"),
      ScopeName("BillingService"),
      ScopeName("Invoices"),
      UUID.fromString("55afeca8-2d67-4174-939a-05bafee61cf5"),
      1,
      3L
    )
    val request = mode match
      case "wrong service"     => original.copy(transactionServiceName = ScopeName("Other"))
      case "wrong group"       => original.copy(transactionGroupName = ScopeName("Other"))
      case "wrong transaction" => original.copy(transactionUUID = UUID.randomUUID())
      case _                   => original
    val work = for
      calls <- IO.ref(List.empty[Delivery])
      registry = new ExecutorRegistryDefault:
        override lazy val dataSource = PostgresUtils.dataSource
        override lazy val callbackClient = new CallbackClient:
          def deliver(d: Delivery): IO[DeliveryResult] =
            calls.update(d :: _) *> IO.defer {
              mode match
                case "timeout" => IO.raiseError(new java.util.concurrent.TimeoutException())
                case "failure" => IO.raiseError(new java.io.IOException())
                case "success during delivery" =>
                  ReceiverStepDefinition.invoke.map { _ =>
                    assert(current.receiver.response.status == 200 && current.receiver.response.body == "RESOLVED")
                    DeliveryResult(DeliveryOutcome.DELIVERED, Some(200))
                  }
                case "lease lost" =>
                  IO.blocking(PostgresUtils.executeInsert("""
                    UPDATE retry_management SET lease_owner='replacement',revision=revision+1;
                  """))
                    .as(DeliveryResult(DeliveryOutcome.DELIVERED))
                case "expiry during delivery" =>
                  IO.blocking(PostgresUtils.executeInsert("UPDATE retry_management SET expires_at=now();"))
                    .as(DeliveryResult(DeliveryOutcome.DELIVERED))
                case "HTTP 200" => IO.pure(DeliveryResult(DeliveryOutcome.DELIVERED, Some(200)))
                case "HTTP 503" => IO.pure(DeliveryResult(DeliveryOutcome.FAILED, Some(503)))
                case "noop" =>
                  val client = new retryagain.executor.CallbackClientDefault:
                    override lazy val http: java.net.http.HttpClient = sys.error("Unexpected network access")
                    override lazy val destinations: com.typesafe.config.Config =
                      sys.error("Unexpected destination lookup")
                  client.deliver(d)
                case "accepted" => IO.pure(DeliveryResult(DeliveryOutcome.DELIVERED))
            }
      _        <- IO.parSequenceN(workers)(List.fill(workers)(registry.executor.execute(request)))
      recorded <- calls.get
    yield recorded
    current.callbacks = work.unsafeRunSync()
  }

  Then("the callback was invoked {int} time(s)") { (count: Int) =>
    assert(current.callbacks.size == count)
  }
  Then("the next retry is due {int} seconds after completion") { (seconds: Int) =>
    assert(PostgresUtils.completionDelay == seconds)
  }
