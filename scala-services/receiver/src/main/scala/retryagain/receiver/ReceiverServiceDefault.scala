package retryagain.receiver

import cats.effect.IO
import cats.effect.IOLocal
import retryagain.api.*
import retryagain.contracts.OriginalJson
import retryagain.contracts.TransactionContract
import retryagain.domain.Receipt
import retryagain.domain.Rejection
import retryagain.persistence.TransactionRepository

trait ReceiverServiceDefault extends ReceiverService[IO]:
  lazy val repository: TransactionRepository
  lazy val requestBody: IOLocal[Option[OriginalJson]]

  def health(): IO[HealthOutput] = IO.pure(HealthOutput("OK"))

  def submitTransaction(transaction: TransactionEnvelope): IO[SubmitTransactionOutput] =
    for
      original <- requestBody.get.flatMap(value => IO.fromOption(value)(InvalidMessage()))
      command  <- IO.fromEither(TransactionContract.submission(transaction, original))
      result <- IO.blocking(repository.receive(command)).handleErrorWith { error =>
        IO.println(s"Transaction storage failed (${error.getClass.getName})") *> IO.raiseError(StorageFailure())
      }
      receipt <- IO.fromEither(result.left.map {
        case Rejection.UnknownPolicy      => UnknownPolicy()
        case Rejection.UnknownTransaction => UnknownTransaction()
        case Rejection.Conflict           => PayloadConflict()
      })
    yield receipt match
      case Receipt.Registered      => SubmitTransactionOutput("PENDING")
      case Receipt.Existing(state) => SubmitTransactionOutput(state, Some(200))
      case Receipt.Resolved        => SubmitTransactionOutput("RESOLVED", Some(200))
