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
  Given("transaction payload as")((json: String) => current.receiver.request.payload = json)
  Given("ReceiverService Http Request Method {word}") { (method: String) =>
    current.receiver.request.method = method.toUpperCase(java.util.Locale.ROOT)
  }
  Given("ReceiverService Http Request Url {string}")((url: String) => current.receiver.request.url = url)
  Given("ReceiverService Http Request Header {word} = {string}") { (key: String, value: String) =>
    current.receiver.request.headers = current.receiver.request.headers.updated(key, value)
  }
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
  def invoke: cats.effect.IO[Unit] =
    (for
      body  <- IOLocal(Option.empty[OriginalJson])
      scope <- retryagain.common.RequestTenant.create
    yield (body, scope)).flatMap { (local, scope) =>
      val registry = new ReceiverRegistryDefault:
        override lazy val access        = if current.cognito then retryagain.common.TestAccess.senderAccess else retryagain.common.TestAccess.access
        override lazy val dataSource    = PostgresUtils.dataSource
        override lazy val tenant        = retryagain.domain.TenantContext.Default
        override lazy val requestTenant = scope
        override lazy val tenantAuthorization =
          retryagain.common.TenantAuthorization.fromRegistry(tenant, current.tenantDomain, tenantRepository)
        override lazy val requestBody = local
      registry.http.app.use(current.receiver.invoke)
    }
