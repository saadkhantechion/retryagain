package retryagain.messaging

import cats.effect.IO
import retryagain.smithy.api.receiver.ExecutionRequest

trait ExecutionConsumer:
  def consume(handle: ExecutionRequest => IO[Unit]): IO[Unit]
