package retryagain.receiver

import cats.effect.IO
import cats.effect.IOLocal
import retryagain.common.transaction.FailedTransactionService
import retryagain.contracts.OriginalJson
import retryagain.messaging.{IngressTopics, IngressWriter}
import retryagain.domain.Receipt
import retryagain.smithy.api.receiver.*

trait ReceiverServiceDefault extends ReceiverService[IO]:
  lazy val failedTransactionService: FailedTransactionService
  lazy val ingress: Option[(IngressTopics, IngressWriter)]
  lazy val requestBody: IOLocal[Option[OriginalJson]]

  def health(): IO[HealthOutput] = IO.pure(HealthOutput("OK"))

  private def authorized(transaction: TransactionEnvelope): IO[OriginalJson] =
    for
      original <- requestBody.get.flatMap(value => IO.fromOption(value)(InvalidMessage()))
      _ <- IO.raiseUnless(original.authorizedService == transaction.transactionServiceName.value)(ServiceForbidden())
    yield original

  def publishTransaction(transaction: TransactionEnvelope): IO[PublishTransactionOutput] =
    for
      original <- authorized(transaction)
      _        <- IO.fromEither(retryagain.contracts.TransactionContract.submission(transaction, original))
      pair     <- IO.fromOption(ingress)(IngressNotConfigured())
      topic    <- IO.fromOption(pair._1.destination(original.authorizedService))(IngressNotConfigured())
      _ <- pair._2
        .send(topic, IngressTopics.key(transaction), original.value.getBytes(java.nio.charset.StandardCharsets.UTF_8))
        .adaptError { case _ => BrokerUnavailable() }
    yield PublishTransactionOutput("PUBLISHED")

  def submitTransaction(transaction: TransactionEnvelope): IO[SubmitTransactionOutput] =
    for
      original <- authorized(transaction)
      receipt  <- failedTransactionService.submit(transaction, original)
    yield receipt match
      case Receipt.Manual          => SubmitTransactionOutput("MANUAL")
      case Receipt.Registered      => SubmitTransactionOutput("PENDING")
      case Receipt.Existing(state) => SubmitTransactionOutput(state, Some(200))
      case Receipt.Resolved        => SubmitTransactionOutput("RESOLVED", Some(200))
