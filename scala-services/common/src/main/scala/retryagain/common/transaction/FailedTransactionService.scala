package retryagain.common.transaction

import cats.effect.IO
import retryagain.contracts.OriginalJson
import retryagain.domain.Receipt
import retryagain.smithy.api.receiver.TransactionEnvelope

trait FailedTransactionService:
  def submit(transaction: TransactionEnvelope, original: OriginalJson): IO[Receipt]
