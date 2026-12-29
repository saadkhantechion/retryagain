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
  val management                 = new HttpExchange
  val receiver                   = new HttpExchange

  var alertCalls: List[java.util.UUID] = Nil
  var credentialCheck: Option[Boolean] = None
  var cognito                          = false
  management.request.headers =
    Map("Host" -> "default.retryagain.test", "Authorization" -> retryagain.common.access.TestAccess.header("operator"))
  receiver.request.headers =
    Map("Host" -> "default.retryagain.test", "Authorization" -> retryagain.common.access.TestAccess.header("sender"))

  lazy val transactionId        = UUID.randomUUID().toString
  lazy val transactionTimestamp = Instant.now().toString

  lazy val executionRequest = ExecutionRequest(
    executionUUID = UUID.randomUUID(),
    transactionUUID = UUID.randomUUID(),
    transactionServiceName = ScopeName("BillingService"),
    transactionGroupName = ScopeName("InvoiceGeneration"),
    retryPolicyUUID = UUID.randomUUID(),
    retryPolicyVersion = 2,
    recordVersion = 17L
  )
  lazy val encodedExecution = ExecutionJson.encode(executionRequest)

  var deliveries: List[ExecutionRequest]                 = Nil
  var publicationFailed                                  = false
  var acknowledgements                                   = 0
  var callbacks: List[retryagain.common.execution.Delivery]        = Nil
  var redacted: Option[Int]                              = None
  var receiverResults: List[(Int, String)]               = Nil
  var concurrentStatuses: List[Int]                      = Nil
  var ingressEvents: List[String]                        = Nil
  var ingressFailure: Option[String]                     = None
  var ingressCalls: Int                                  = 0
  var ingressBridge: Option[String]                      = None
  var publishedIngress: Option[(String, String, String)] = None
  var bulkId: UUID                                       = UUID.randomUUID()
