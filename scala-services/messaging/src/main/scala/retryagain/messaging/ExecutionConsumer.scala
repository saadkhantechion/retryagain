package retryagain.messaging

import cats.effect.IO
import retryagain.api.ExecutionRequest

trait ExecutionConsumer:
  def consume(handle: ExecutionRequest => IO[Unit]): IO[Unit]
