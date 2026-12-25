package retryagain.receiver

import cats.effect.IO
import cats.effect.IOLocal
import retryagain.api.ReceiverService
import retryagain.contracts.OriginalJson
import retryagain.persistence.PostgresTransactionRepository
import retryagain.persistence.TransactionRepository

import javax.sql.DataSource

trait ReceiverRegistryDefault extends ReceiverRegistry:
  self =>
  lazy val dataSource: DataSource
  lazy val requestBody: IOLocal[Option[OriginalJson]]

  override lazy val repository: TransactionRepository = new PostgresTransactionRepository:
    override lazy val dataSource = self.dataSource

  override lazy val service: ReceiverService[IO] = new ReceiverServiceDefault:
    override lazy val repository  = self.repository
    override lazy val requestBody = self.requestBody

  override lazy val http: ReceiverHttp = new ReceiverHttpDefault:
    override lazy val service     = self.service
    override lazy val requestBody = self.requestBody
