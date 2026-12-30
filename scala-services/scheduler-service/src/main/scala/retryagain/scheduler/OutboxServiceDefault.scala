package retryagain.scheduler
import cats.effect.IO
import retryagain.common.outbox.OutboxRepository
import retryagain.messaging.ExecutionPublisher

trait OutboxServiceDefault extends OutboxService:
  lazy val outbox: OutboxRepository
  lazy val publisher: ExecutionPublisher

  def publishNext: IO[Boolean] = outbox.reserve.flatMap {
    case None       => IO.pure(false)
    case Some(item) => publisher.publish(item.request) *> outbox.acknowledge(item)
  }
