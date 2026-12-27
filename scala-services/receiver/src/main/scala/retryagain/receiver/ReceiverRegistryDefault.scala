package retryagain.receiver

import cats.effect.IO
import cats.effect.IOLocal
import retryagain.common.FailedTransactionRepository
import retryagain.common.FailedTransactionRepositoryDefault
import retryagain.common.FailedTransactionService
import retryagain.common.FailedTransactionServiceDefault
import retryagain.contracts.OriginalJson
import retryagain.smithy.api.receiver.ReceiverService

trait ReceiverRegistryDefault extends ReceiverRegistry with retryagain.common.TenantRegistryBindings:
  self =>
  lazy val requestTenant: retryagain.common.RequestTenant
  lazy val tenantAuthorization: retryagain.common.TenantAuthorization =
    retryagain.common.TenantAuthorization.configured(tenant, tenantRepository)
  private lazy val scopedDatabase = database.forRequest(requestTenant)
  lazy val tenantRepository: retryagain.common.TenantRepository = new retryagain.common.TenantRepositoryDefault:
    override lazy val dataSource = self.dataSource
  lazy val access: retryagain.common.AccessControl = retryagain.common.AccessControl.receiver
  lazy val requestBody: IOLocal[Option[OriginalJson]]

  override lazy val repository: FailedTransactionRepository = new FailedTransactionRepositoryDefault:
    override lazy val database = self.scopedDatabase

  override lazy val failedTransactionService: FailedTransactionService = new FailedTransactionServiceDefault:
    override lazy val repository = self.repository

  override lazy val service: ReceiverService[IO] = new ReceiverServiceDefault:
    override lazy val failedTransactionService = self.failedTransactionService
    override lazy val requestBody              = self.requestBody

  override lazy val http: ReceiverHttp = new ReceiverHttpDefault:
    override lazy val requestTenant       = self.requestTenant
    override lazy val tenantAuthorization = self.tenantAuthorization
    override lazy val access              = self.access
    override lazy val service             = self.service
    override lazy val requestBody         = self.requestBody
