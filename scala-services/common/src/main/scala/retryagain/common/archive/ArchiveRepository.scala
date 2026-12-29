package retryagain.common.archive

import cats.effect.IO
import retryagain.smithy.api.archive.*

trait ArchiveRepository:
  def status: IO[ArchiveStatus]
  def preview(days: Int): IO[ArchivePreview]
  def enqueue(days: Int, actor: String): IO[Option[ArchiveRun]]
  def schedule(days: Int, hours: Int, actor: String): IO[ArchiveSchedule]
  def disable: IO[Unit]
