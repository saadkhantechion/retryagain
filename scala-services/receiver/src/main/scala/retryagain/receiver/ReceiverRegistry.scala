package retryagain.receiver

import cats.effect.IO
import retryagain.api.ReceiverService
import retryagain.persistence.TransactionRepository

trait ReceiverRegistry:
  lazy val repository: TransactionRepository
  lazy val service: ReceiverService[IO]
  lazy val http: ReceiverHttp
