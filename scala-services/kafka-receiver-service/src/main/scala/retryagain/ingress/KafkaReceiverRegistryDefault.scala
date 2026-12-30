package retryagain.ingress

import retryagain.common.database.DatabaseBindings
import retryagain.common.transaction.{
  FailedTransactionRepository,
  FailedTransactionRepositoryDefault,
  FailedTransactionService,
  FailedTransactionServiceDefault
}
import retryagain.messaging.{IngressWriter, IngressTopics}
import scala.concurrent.duration.*

trait KafkaReceiverRegistryDefault extends KafkaReceiverRegistry with DatabaseBindings:
  self =>
  lazy val topics: IngressTopics
  lazy val writer: IngressWriter
  lazy val retries: Int
  lazy val delay: FiniteDuration
  override lazy val repository: FailedTransactionRepository = new FailedTransactionRepositoryDefault:
    override lazy val database = self.database
  override lazy val service: FailedTransactionService = new FailedTransactionServiceDefault:
    override lazy val repository = self.repository
  override lazy val receiver: KafkaReceiver = new KafkaReceiverDefault:
    override lazy val service = self.service
    override lazy val topics  = self.topics
    override lazy val writer  = self.writer
    override lazy val retries = self.retries
    override lazy val delay   = self.delay
