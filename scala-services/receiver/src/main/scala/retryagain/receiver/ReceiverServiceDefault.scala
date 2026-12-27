package retryagain.receiver

import cats.effect.IO
import cats.effect.IOLocal
import retryagain.common.FailedTransactionService
import retryagain.contracts.OriginalJson
import retryagain.domain.Receipt
import retryagain.smithy.api.receiver.*

trait ReceiverServiceDefault extends ReceiverService[IO]:
  lazy val failedTransactionService: FailedTransactionService
  lazy val requestBody: IOLocal[Option[OriginalJson]]

  def health(): IO[HealthOutput] = IO.pure(HealthOutput("OK"))

  def submitTransaction(transaction: TransactionEnvelope): IO[SubmitTransactionOutput] =
    for
      original <- requestBody.get.flatMap(value => IO.fromOption(value)(InvalidMessage()))
      _ <- IO.raiseUnless(original.authorizedService == transaction.transactionServiceName.value)(ServiceForbidden())
      receipt <- failedTransactionService.submit(transaction, original)
    yield receipt match
      case Receipt.Registered      => SubmitTransactionOutput("PENDING")
      case Receipt.Existing(state) => SubmitTransactionOutput(state, Some(200))
      case Receipt.Resolved        => SubmitTransactionOutput("RESOLVED", Some(200))
