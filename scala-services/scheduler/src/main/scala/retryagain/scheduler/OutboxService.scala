package retryagain.scheduler
import cats.effect.IO

trait OutboxService:
  def publishNext: IO[Boolean]
