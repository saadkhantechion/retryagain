package retryagain.management.archive

import cats.effect.IO
import retryagain.smithy.api.archive.ArchiveSchedule
import java.util.UUID

trait ArchiveEventBridge:
  def get: IO[Option[ArchiveSchedule]]
  def put(days: Int, hours: Int): IO[ArchiveSchedule]
  def pause(paused: Boolean): IO[Option[ArchiveSchedule]]
  def delete: IO[Unit]
  def invoke(id: UUID): IO[Unit]
  def configurePurge(days: Int, enabled: Boolean): IO[Unit]
