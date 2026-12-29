package retryagain.common.transaction

import cats.effect.IO
import retryagain.domain.*

trait FailedTransactionRepository:
  def receive(command: Submission): IO[Either[Rejection, Receipt]]
