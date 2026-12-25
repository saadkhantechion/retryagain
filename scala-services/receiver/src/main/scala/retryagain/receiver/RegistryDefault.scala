package retryagain.receiver

import cats.effect.{IO, IOLocal}
import javax.sql.DataSource
import retryagain.api.ReceiverService
import retryagain.contracts.OriginalJson
import retryagain.migrator.{DatabaseMigrator, FlywayMigrator}
import retryagain.persistence.{PostgresTransactionRepository, TransactionRepository}

trait RegistryDefault extends Registry:
  self =>
  lazy val dataSource: DataSource
  lazy val requestBody: IOLocal[Option[OriginalJson]]

  override lazy val repository: TransactionRepository = new PostgresTransactionRepository:
    override lazy val dataSource = self.dataSource

  override lazy val migrator: DatabaseMigrator = new FlywayMigrator:
    override lazy val source = self.dataSource
    override lazy val includeDemo = true

  override lazy val service: ReceiverService[IO] = new ReceiverServiceDefault:
    override lazy val repository = self.repository
    override lazy val requestBody = self.requestBody

  override lazy val http: ReceiverHttp = new ReceiverHttpDefault:
    override lazy val service = self.service
    override lazy val requestBody = self.requestBody
