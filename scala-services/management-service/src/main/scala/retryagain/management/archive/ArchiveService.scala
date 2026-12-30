package retryagain.management.archive

import cats.effect.IO
import retryagain.smithy.api.archive.*

trait ArchiveService:
  def status: IO[ArchiveStatus]
  def preview(days: Int): IO[ArchivePreview]
  def start(days: Int, actor: String): IO[ArchiveRun]
  def schedule(days: Int, hours: Int, actor: String): IO[ArchiveSchedule]
  def pause(paused: Boolean, actor: String): IO[ArchiveSchedule]
  def disable: IO[Unit]
