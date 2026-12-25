package retryagain.executor

import cats.effect.IO
import retryagain.api.ExecutionRequest

trait RetryExecutor:
  /** Check the scoped revision and terminal state before retrieving a payload. */
  def execute(request: ExecutionRequest): IO[Unit]
