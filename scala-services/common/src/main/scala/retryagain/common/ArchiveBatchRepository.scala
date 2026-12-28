package retryagain.common

import cats.effect.IO

trait ArchiveBatchRepository:
  def tick(limit: Int): IO[Unit]
