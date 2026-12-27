package cucumber.state

import retryagain.messaging.ExecutionJson
import retryagain.smithy.api.receiver.ExecutionRequest
import retryagain.smithy.api.receiver.ScopeName

import java.time.Instant
import java.util.UUID

/** Shared by sequential Cucumber steps. Resolve current inside each step, after the Before hook. */
object ScenarioState:
  private var active = new ScenarioState

  def current: ScenarioState = active

  def clear(): Unit = active = new ScenarioState

final class ScenarioState private ():
  var nextDue: Option[Instant]   = None
  var claimed: Option[Int]       = None
  var closedRetries: Option[Int] = None
  val platform                   = new HttpExchange
  val management                 = new HttpExchange
  val receiver                   = new HttpExchange

  var cognito = false
  var tenantDomain = "retryagain.test"
  management.request.headers =
    Map("Host" -> "default.retryagain.test", "Authorization" -> retryagain.common.TestAccess.header("operator"))
  receiver.request.headers =
    Map("Host" -> "default.retryagain.test", "Authorization" -> retryagain.common.TestAccess.header("sender"))

  lazy val transactionId        = UUID.randomUUID().toString
  lazy val transactionTimestamp = Instant.now().toString

  lazy val executionRequest = ExecutionRequest(
    tenantId = currentTenant.tenantId,
    executionUUID = UUID.randomUUID(),
    transactionUUID = UUID.randomUUID(),
    transactionServiceName = ScopeName("BillingService"),
    transactionGroupName = ScopeName("InvoiceGeneration"),
    retryPolicyUUID = UUID.randomUUID(),
    retryPolicyVersion = 2,
    recordVersion = 17L
  )
  lazy val encodedExecution = ExecutionJson.encode(executionRequest)

  var deliveries: List[ExecutionRequest]          = Nil
  var publicationFailed                           = false
  var acknowledgements                            = 0
  var callbacks: List[retryagain.common.Delivery] = Nil
  var redacted: Option[Int]                       = None
  var concurrentStatuses: List[Int]               = Nil

  var currentTenant                                 = retryagain.domain.TenantContext.Default
  var platformScenario                              = false
  var resolvedTenant: Option[UUID]                  = None
  var tenantDenied                                  = false
  var connectionReset                               = false
  var observedSchema: Option[String]                = None
  var tenantResponses: List[(String, HttpExchange)] = Nil
