package retryagain.messaging

import cats.effect.IO
import retryagain.api.ExecutionRequest

trait ExecutionPublisher:
  def publish(request: ExecutionRequest): IO[Unit]
