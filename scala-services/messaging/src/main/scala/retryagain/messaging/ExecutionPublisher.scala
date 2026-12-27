package retryagain.messaging

import cats.effect.IO
import retryagain.smithy.api.receiver.ExecutionRequest

trait ExecutionPublisher:
  def publish(request: ExecutionRequest): IO[Unit]
