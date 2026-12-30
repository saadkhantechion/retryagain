package retryagain.archive

import cats.effect.IO
import scala.concurrent.duration.FiniteDuration

trait ArchiveWorkerDefault extends ArchiveWorker:
  lazy val repository: ArchiveBatchRepository

  override def poll(limit: Int): IO[Unit] = repository.tick(limit)

  override def run(limit: Int, interval: FiniteDuration): IO[Unit] =
    (poll(limit).handleErrorWith(e => IO.println(s"Archive discovery failed: ${e.getClass.getSimpleName}")) *>
      IO.sleep(interval)).foreverM
