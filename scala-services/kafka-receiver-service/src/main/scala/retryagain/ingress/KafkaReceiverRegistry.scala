package retryagain.ingress

import retryagain.common.transaction.{FailedTransactionRepository, FailedTransactionService}

trait KafkaReceiverRegistry:
  lazy val repository: FailedTransactionRepository
  lazy val service: FailedTransactionService
  lazy val receiver: KafkaReceiver
