package retryagain.management

import cats.effect.IO
import retryagain.smithy.api.archive.*
import cats.effect.IOLocal
import retryagain.management.archive.ArchiveService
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
  def pauseArchiveSchedule(): IO[ArchiveSchedule] = actor.flatMap(service.pause(true, _))
  def resumeArchiveSchedule(): IO[ArchiveSchedule] = actor.flatMap(service.pause(false, _))
  def disableArchiveSchedule(): IO[Unit] = service.disable
