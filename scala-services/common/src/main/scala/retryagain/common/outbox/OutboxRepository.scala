package retryagain.common.outbox

import cats.effect.IO
import retryagain.smithy.api.receiver.ExecutionRequest

import java.util.UUID

final case class Publication(token: UUID, request: ExecutionRequest)

trait OutboxRepository:
  def reserve: IO[Option[Publication]]
  def acknowledge(publication: Publication): IO[Boolean]
