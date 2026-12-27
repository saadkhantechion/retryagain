package retryagain.executor

import cats.effect.IO
import retryagain.smithy.api.receiver.ExecutionRequest

trait RetryExecutor:
  /** Check the scoped revision and terminal state before retrieving a payload. */
  def execute(request: ExecutionRequest): IO[Unit]
