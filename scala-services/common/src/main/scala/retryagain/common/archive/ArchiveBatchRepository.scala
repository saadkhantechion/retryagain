package retryagain.common.archive

import cats.effect.IO

trait ArchiveBatchRepository:
  def tick(limit: Int): IO[Unit]
