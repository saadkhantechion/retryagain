package retryagain.archive

import cats.effect.IO

trait ArchiveBatchRepository:
  def tick(limit: Int): IO[Unit]
  def manual(runId: java.util.UUID, limit: Int, maxBatches: Int): IO[Unit]
  def scheduled(occurrence: java.util.UUID, ageDays: Int, limit: Int, maxBatches: Int): IO[Unit]
  def purge(occurrence: java.util.UUID, days: Int, limit: Int, maxBatches: Int): IO[Unit]
