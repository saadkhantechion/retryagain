package retryagain.receiver

import cats.effect.IO
import retryagain.api.ReceiverService
import retryagain.migrator.DatabaseMigrator
import retryagain.persistence.TransactionRepository

trait Registry:
  lazy val repository: TransactionRepository
  lazy val migrator: DatabaseMigrator
  lazy val service: ReceiverService[IO]
  lazy val http: ReceiverHttp
