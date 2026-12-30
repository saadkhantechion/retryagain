package retryagain.receiver

import cats.effect.IO
import retryagain.common.transaction.FailedTransactionRepository
import retryagain.common.transaction.FailedTransactionService
import retryagain.smithy.api.receiver.ReceiverService

trait ReceiverRegistry:
  lazy val repository: FailedTransactionRepository
  lazy val failedTransactionService: FailedTransactionService
  lazy val service: ReceiverService[IO]
  lazy val http: ReceiverHttp
