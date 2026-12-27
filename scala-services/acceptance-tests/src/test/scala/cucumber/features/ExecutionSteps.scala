package cucumber.features

import cucumber.state.ScenarioState.current
import io.cucumber.scala.EN
import io.cucumber.scala.ScalaDsl
import retryagain.messaging.ExecutionJson
import smithy4s.Document.DObject
import smithy4s.json.Json

class ExecutionSteps extends ScalaDsl with EN:
  Given("a scoped execution request")(assert(current.encodedExecution.size > 0))
  Then("its JSON round trip preserves both versions and contains no business payload") {
    assert(ExecutionJson.decode(current.encodedExecution) == Right(current.executionRequest))
    val expected = Set(
      "tenantId",
      "executionUUID",
      "transactionUUID",
      "transactionServiceName",
      "transactionGroupName",
      "retryPolicyUUID",
      "retryPolicyVersion",
      "recordVersion"
    )
    assert(Json.readDocument(current.encodedExecution).exists {
      case DObject(fields) => fields.keySet == expected
      case _               => false
    })
  }
