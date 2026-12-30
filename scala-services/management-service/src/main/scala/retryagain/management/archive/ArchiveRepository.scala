package retryagain.management.archive

import cats.effect.IO
import retryagain.smithy.api.archive.*

trait ArchiveRepository:
  def status: IO[ArchiveStatus]
  def preview(days: Int): IO[ArchivePreview]
  def enqueue(days: Int, actor: String): IO[Option[ArchiveRun]]
  def schedule(days: Int, hours: Int, actor: String): IO[ArchiveSchedule]
  def pause(paused: Boolean, actor: String): IO[Option[ArchiveSchedule]]
  def dispatchFailed(id: java.util.UUID): IO[Unit]
  def disable: IO[Unit]
