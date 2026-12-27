package retryagain.scheduler
import retryagain.common.*

trait SchedulerRegistryDefault extends SchedulerRegistry with retryagain.common.TenantRegistryBindings:
  self =>
  override lazy val repository: RetryManagementRepository = new RetryManagementRepositoryDefault:
    override lazy val database = self.database
    override lazy val tenant   = self.tenant
  override lazy val service: RetryManagementService = new RetryManagementServiceDefault:
    override lazy val repository = self.repository
  override lazy val scheduler: RetryScheduler = new RetrySchedulerDefault:
    override lazy val service = self.service
  override lazy val outbox: OutboxRepository = new OutboxRepositoryDefault:
    override lazy val database = self.database
    override lazy val tenant   = self.tenant
  def relay(client: retryagain.messaging.ExecutionPublisher): OutboxService = new OutboxServiceDefault:
    override lazy val outbox    = self.outbox
    override lazy val publisher = client
  override lazy val retention: RetentionRepository = new RetentionRepositoryDefault:
    override lazy val database = self.database
    override lazy val tenant   = self.tenant
