package retryagain.receiver

import cats.effect.IO
import cats.effect.IOLocal
import retryagain.common.FailedTransactionRepository
import retryagain.common.FailedTransactionRepositoryDefault
import retryagain.common.FailedTransactionService
import retryagain.common.FailedTransactionServiceDefault
import retryagain.contracts.OriginalJson
import retryagain.messaging.{IngressTopics, IngressWriter}
import retryagain.smithy.api.receiver.ReceiverService

trait ReceiverRegistryDefault extends ReceiverRegistry with retryagain.common.DatabaseBindings:
  self =>
  lazy val access: retryagain.common.AccessControl         = retryagain.common.AccessControl.receiver
  lazy val ingress: Option[(IngressTopics, IngressWriter)] = None
  lazy val requestBody: IOLocal[Option[OriginalJson]]

  override lazy val repository: FailedTransactionRepository = new FailedTransactionRepositoryDefault:
    override lazy val database = self.database

  override lazy val failedTransactionService: FailedTransactionService = new FailedTransactionServiceDefault:
    override lazy val repository = self.repository

  override lazy val service: ReceiverService[IO] = new ReceiverServiceDefault:
    override lazy val ingress                  = self.ingress
    override lazy val failedTransactionService = self.failedTransactionService
    override lazy val requestBody              = self.requestBody

  override lazy val http: ReceiverHttp = new ReceiverHttpDefault:
    override lazy val access      = self.access
    override lazy val service     = self.service
    override lazy val requestBody = self.requestBody
