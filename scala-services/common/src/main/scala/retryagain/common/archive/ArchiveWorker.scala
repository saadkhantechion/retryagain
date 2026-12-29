package retryagain.common.archive

import cats.effect.IO
import scala.concurrent.duration.*

final class ArchiveWorker(repository: ArchiveBatchRepository):
  def poll(limit: Int): IO[Unit] = repository.tick(limit)

  def run(limit: Int, interval: FiniteDuration): IO[Unit] =
    (poll(limit).handleErrorWith(e => IO.println(s"Archive discovery failed: ${e.getClass.getSimpleName}")) *>
      IO.sleep(interval)).foreverM
