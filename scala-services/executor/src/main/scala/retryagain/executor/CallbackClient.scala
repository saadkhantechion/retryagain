package retryagain.executor

import cats.effect.IO
import retryagain.domain.TransactionKey

trait CallbackClient:
  def deliver(key: TransactionKey, payload: String): IO[Unit]
