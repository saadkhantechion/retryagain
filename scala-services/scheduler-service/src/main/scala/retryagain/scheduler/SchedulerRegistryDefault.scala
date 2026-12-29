package retryagain.scheduler
import retryagain.common.archive.{RetentionRepository, RetentionRepositoryDefault}
import retryagain.common.outbox.{OutboxRepository, OutboxRepositoryDefault}
import retryagain.common.scheduler.{
  RetryManagementRepository,
  RetryManagementRepositoryDefault,
  RetryManagementService,
  RetryManagementServiceDefault
}

trait SchedulerRegistryDefault extends SchedulerRegistry with retryagain.common.database.DatabaseBindings:
  self =>
  override lazy val repository: RetryManagementRepository = new RetryManagementRepositoryDefault:
    override lazy val database = self.database
  override lazy val service: RetryManagementService = new RetryManagementServiceDefault:
    override lazy val repository = self.repository
  override lazy val scheduler: RetryScheduler = new RetrySchedulerDefault:
    override lazy val service = self.service
  override lazy val outbox: OutboxRepository = new OutboxRepositoryDefault:
    override lazy val database = self.database
  def relay(client: retryagain.messaging.ExecutionPublisher): OutboxService = new OutboxServiceDefault:
    override lazy val outbox    = self.outbox
    override lazy val publisher = client
  override lazy val retention: RetentionRepository = new RetentionRepositoryDefault:
    override lazy val database = self.database
