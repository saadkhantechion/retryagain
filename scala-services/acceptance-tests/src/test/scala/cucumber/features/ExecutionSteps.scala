package cucumber.features

import io.cucumber.scala.EN
import io.cucumber.scala.ScalaDsl
import retryagain.api.ExecutionRequest
import retryagain.api.ScopeName
import retryagain.messaging.ExecutionJson
import smithy4s.Document.DObject
import smithy4s.json.Json

import java.util.UUID

class ExecutionSteps extends ScalaDsl with EN:
  private lazy val request = ExecutionRequest(
    executionUUID = UUID.randomUUID(),
    transactionUUID = UUID.randomUUID(),
    transactionServiceName = ScopeName("BillingService"),
    transactionGroupName = ScopeName("InvoiceGeneration"),
    retryPolicyUUID = UUID.randomUUID(),
    retryPolicyVersion = 2,
    recordVersion = 17L
  )
  private lazy val encoded = ExecutionJson.encode(request)
  Given("a scoped execution request")(assert(encoded.size > 0))
  Then("its JSON round trip preserves both versions and contains no business payload") {
    assert(ExecutionJson.decode(encoded) == Right(request))
    val expected = Set(
      "executionUUID",
      "transactionUUID",
      "transactionServiceName",
      "transactionGroupName",
      "retryPolicyUUID",
      "retryPolicyVersion",
      "recordVersion"
    )
    assert(Json.readDocument(encoded).exists {
      case DObject(fields) => fields.keySet == expected
      case _               => false
    })
  }
