package retryagain.common

import cats.effect.IO
import retryagain.smithy.api.callback.CallbackEndpoint
import retryagain.smithy.api.policy.RetryInterval
import retryagain.smithy.api.receiver.ExecutionRequest

final case class Delivery(
    request: ExecutionRequest,
    endpoint: CallbackEndpoint,
    payload: String,
    nativeJson: Boolean,
    interval: RetryInterval,
    number: Int
):
  override def toString: String = s"Delivery(${request.executionUUID},[redacted])"
  // Stable even if a lost lease causes a replacement execution UUID.
  def key: String =
    val scope = List(
      request.tenantId.toString,
      request.transactionServiceName.value,
      request.transactionGroupName.value,
      request.transactionUUID.toString,
      number.toString
    ).map(s => s"${s.length}:$s").mkString
    java.util.UUID.nameUUIDFromBytes(scope.getBytes(java.nio.charset.StandardCharsets.UTF_8)).toString

enum DeliveryOutcome:
  case DELIVERED, FAILED, TIMEOUT

final case class DeliveryResult(outcome: DeliveryOutcome, httpStatus: Option[Int] = None)

trait ExecutionRepository:
  def claim(request: ExecutionRequest): IO[Option[Delivery]]
  def complete(delivery: Delivery, result: DeliveryResult): IO[Unit]
