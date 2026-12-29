package retryagain.scheduler
import retryagain.common.archive.RetentionRepository
import retryagain.common.outbox.OutboxRepository
import retryagain.common.scheduler.{RetryManagementRepository, RetryManagementService}

trait SchedulerRegistry:
  lazy val repository: RetryManagementRepository
  lazy val service: RetryManagementService
  lazy val scheduler: RetryScheduler
  lazy val outbox: OutboxRepository
  def relay(publisher: retryagain.messaging.ExecutionPublisher): OutboxService
  lazy val retention: RetentionRepository
