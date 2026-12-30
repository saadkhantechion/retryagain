package cucumber.features

import cats.effect.unsafe.implicits.global
import com.typesafe.config.ConfigFactory
import io.cucumber.scala.{EN, ScalaDsl}
import java.net.URI
import java.net.http.HttpClient
import java.util.UUID
import retryagain.common.execution.{Delivery, DeliveryOutcome}
import retryagain.smithy.api.callback.{CallbackEndpoint, SqsDestination}
import retryagain.smithy.api.policy.{FixedInterval, RetryInterval}
import retryagain.smithy.api.receiver.{ExecutionRequest, ScopeName}
import retryagain.transport.CallbackSender
import scala.util.Using
import software.amazon.awssdk.regions.Region
import software.amazon.awssdk.services.sqs.SqsClient

class SqsCallbackSteps extends ScalaDsl with EN:
  private val config = ConfigFactory.load().getConfig("retryagain.ftests.aws")
  private val endpoint = URI.create(config.getString("endpoints.sqs"))
  private val region = Region.US_EAST_1
  private val payload = """{"invoice":"INV-42"}"""
  private var queue = Option.empty[String]
  private var outcome = Option.empty[DeliveryOutcome]

  private def withQueueClient[A](f: SqsClient => A): A =
    require(endpoint.getHost == "127.0.0.1")
    Using.resource(SqsClient.builder().region(region).endpointOverride(endpoint).build())(f)

  Given("an empty Floci queue for invoice callbacks") {
    withQueueClient { client =>
      val url = client.createQueue(_.queueName(s"invoice-${UUID.randomUUID()}")).queueUrl()
      queue = Some(endpoint.resolve(URI.create(url).getPath).toString)
    }
  }

  When("the callback sender delivers an invoice to the queue") {
    val sender = new CallbackSender:
      lazy val destinations = config
      lazy val http = HttpClient.newHttpClient()
    val request = ExecutionRequest(UUID.randomUUID(), UUID.randomUUID(), ScopeName("BillingService"),
      ScopeName("Invoices"), UUID.randomUUID(), 1, 1L)
    val destination = CallbackEndpoint.SqsCase(SqsDestination(queue.get, region.id()))
    val delivery = Delivery(request, destination, payload, true, RetryInterval.FixedCase(FixedInterval(30)), 1)
    outcome = Some(sender.deliver(delivery).unsafeRunSync().outcome)
  }

  Then("the queue receives the original invoice payload") {
    assert(outcome.contains(DeliveryOutcome.DELIVERED))
    withQueueClient { client =>
      val messages = client.receiveMessage(_.queueUrl(queue.get).waitTimeSeconds(3)).messages()
      assert(messages.size() == 1 && messages.get(0).body() == payload)
    }
  }

  After { (_: io.cucumber.scala.Scenario) =>
    queue.foreach(url => withQueueClient(_.deleteQueue(_.queueUrl(url))))
  }
