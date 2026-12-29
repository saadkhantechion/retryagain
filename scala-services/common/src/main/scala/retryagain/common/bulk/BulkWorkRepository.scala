package retryagain.common.bulk

import cats.effect.IO
import retryagain.smithy.api.recovery.BulkRetryRequest
import java.util.UUID

final case class OutgoingBatch(request: BulkRetryRequest, failed: Boolean)
final case class Redelivery(id: UUID, topic: String, key: String, body: Array[Byte]):
  override def toString: String = s"Redelivery($id,[redacted])"

trait BulkWorkRepository:
  def claim: IO[Option[OutgoingBatch]]
  def process(request: BulkRetryRequest): IO[Unit]
  def fail(request: BulkRetryRequest): IO[Unit]
  def remember(source: String, reason: String, batch: Option[BulkRetryRequest], message: Option[Redelivery]): IO[Unit]
  def claimLetter: IO[Option[Redelivery]]
  def published(id: UUID): IO[Unit]
  def expire: IO[Unit]
