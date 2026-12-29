package retryagain.common.transaction

import retryagain.common.database.Storage

import cats.effect.IO
import retryagain.contracts.OriginalJson
import retryagain.contracts.TransactionContract
import retryagain.domain.Receipt
import retryagain.domain.Rejection
import retryagain.smithy.api.receiver.*

trait FailedTransactionServiceDefault extends FailedTransactionService:
  lazy val repository: FailedTransactionRepository

  def submit(transaction: TransactionEnvelope, original: OriginalJson): IO[Receipt] =
    for
      command <- IO.fromEither(TransactionContract.submission(transaction, original))
      result  <- Storage(repository.receive(command))
      receipt <- IO.fromEither(result.left.map {
        case Rejection.UnknownPolicy      => UnknownPolicy()
        case Rejection.UnknownTransaction => UnknownTransaction()
        case Rejection.Conflict           => PayloadConflict()
      })
    yield receipt
