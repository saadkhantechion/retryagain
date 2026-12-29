package cucumber.features

import cats.effect.IOLocal
import cats.effect.unsafe.implicits.global
import cucumber.state.ScenarioState.current
import cucumber.utils.PostgresUtils
import io.cucumber.scala.EN
import io.cucumber.scala.ScalaDsl
import retryagain.contracts.OriginalJson
import retryagain.receiver.ReceiverRegistryDefault

class ReceiverStepDefinition extends ScalaDsl with EN:
  When("the New York business calendar adjusts {string}") { (candidate: String) =>
    current.nextDue = Some(PostgresUtils.calendarDue(java.time.Instant.parse(candidate)))
  }
  Given("transaction payload as")((json: String) => current.receiver.request.payload = json)
  Given("ReceiverService Http Request Method {word}") { (method: String) =>
    current.receiver.request.method = method.toUpperCase(java.util.Locale.ROOT)
  }
  Given("ReceiverService Http Request Url {string}")((url: String) => current.receiver.request.url = url)
  Given("ReceiverService Http Request Header {word} = {string}") { (key: String, value: String) =>
    current.receiver.request.headers = current.receiver.request.headers.updated(key, value)
  }
  Given("the Kafka publisher is {word}")((mode: String) => current.ingressBridge = Some(mode))
  Then("the original message was published with its scoped Kafka key") {
    val expected = (
      "retryagain.ingress.billing",
      "BillingService/Invoices/459d4063-fbae-41d5-96cf-9b70aa90f311",
      current.receiver.request.payload
    )
    assert(current.publishedIngress.contains(expected))
  }
  Then("no Kafka message was published")(assert(current.publishedIngress.isEmpty))
  When("I invoke ReceiverService Http Request") {
    ReceiverStepDefinition.invoke.unsafeRunSync()
  }
  Then("I should get ReceiverService Http Response StatusCode = {int}") { (expected: Int) =>
    assert(
      current.receiver.response.status == expected,
      s"Expected $expected, got ${current.receiver.response.status}: ${current.receiver.response.body.take(200)}"
    )
  }
  Then("I should get ReceiverService Response body = {string}") { (expected: String) =>
    assert(current.receiver.response.body == expected, s"Received ${current.receiver.response.body}")
  }

object ReceiverStepDefinition:
  def invoke: cats.effect.IO[Unit] = app(PostgresUtils.dataSource).use(current.receiver.invoke)

  def app(source: javax.sql.DataSource): cats.effect.Resource[cats.effect.IO, org.http4s.HttpApp[cats.effect.IO]] =
    cats.effect.Resource.eval(IOLocal(Option.empty[OriginalJson])).flatMap { local =>
      val registry = new ReceiverRegistryDefault:
        override lazy val ingress = current.ingressBridge.map { mode =>
          val config = com.typesafe.config.ConfigFactory
            .parseString("dlq=dead")
            .withValue(
              "mappings",
              com.typesafe.config.ConfigValueFactory
                .fromAnyRef("""{"retryagain.ingress.billing":"BillingService","retryagain.ingress.orders":"Orders"}""")
            )
          val topics = retryagain.messaging.IngressTopics.load(config)
          val writer = new retryagain.messaging.IngressWriter:
            def send(
                topic: String,
                key: String,
                value: Array[Byte],
                headers: Map[String, String]
            ): cats.effect.IO[Unit] =
              cats.effect.IO {
                if mode == "offline" then throw new IllegalStateException("offline")
                assert(headers.isEmpty)
                current.publishedIngress =
                  Some((topic, key, new String(value, java.nio.charset.StandardCharsets.UTF_8)))
              }
          topics -> writer
        }
        override lazy val access =
          if current.cognito then retryagain.common.access.TestAccess.senderAccess else retryagain.common.access.TestAccess.access
        override lazy val dataSource  = source
        override lazy val requestBody = local
      registry.http.app
    }
