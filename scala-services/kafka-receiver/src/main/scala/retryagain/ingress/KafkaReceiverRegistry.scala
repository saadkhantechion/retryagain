package retryagain.ingress

import retryagain.common.{FailedTransactionService, FailedTransactionRepository}

trait KafkaReceiverRegistry:
  lazy val repository: FailedTransactionRepository
  lazy val service: FailedTransactionService
  lazy val receiver: KafkaReceiver
