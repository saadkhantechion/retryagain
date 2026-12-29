package retryagain.management

import cats.effect.IO
import retryagain.smithy.api.archive.*
import cats.effect.IOLocal
import retryagain.common.archive.ArchiveService
import retryagain.smithy.api.receiver.StorageFailure

trait ArchiveApiDefault extends ArchiveApi[IO]:
  lazy val service: ArchiveService
  lazy val subject: IOLocal[Option[String]]
  private def actor = subject.get.flatMap(IO.fromOption(_)(StorageFailure()))

  def getArchive(): IO[ArchiveStatus]                  = service.status
  def previewArchive(ageDays: Int): IO[ArchivePreview] = service.preview(ageDays)
  def startArchive(ageDays: Int): IO[ArchiveRun]       = actor.flatMap(service.start(ageDays, _))
  def setArchiveSchedule(ageDays: Int, everyHours: Int): IO[ArchiveSchedule] =
    actor.flatMap(service.schedule(ageDays, everyHours, _))
  def disableArchiveSchedule(): IO[Unit] = service.disable
