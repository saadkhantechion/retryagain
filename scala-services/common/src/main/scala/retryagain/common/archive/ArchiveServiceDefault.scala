package retryagain.common.archive

import retryagain.common.database.Storage

import cats.effect.IO
import retryagain.smithy.api.archive.*

trait ArchiveServiceDefault extends ArchiveService:
  lazy val repository: ArchiveRepository

  private def validate(days: Int, hours: Int = 1): IO[Unit] =
    IO.raiseUnless(days >= 1 && days <= 36500 && hours >= 1 && hours <= 8760)(InvalidArchiveRequest())

  def status: IO[ArchiveStatus]              = Storage(repository.status)
  def preview(days: Int): IO[ArchivePreview] = validate(days) *> Storage(repository.preview(days))
  def start(days: Int, actor: String): IO[ArchiveRun] =
    validate(days) *> Storage(repository.enqueue(days, actor)).flatMap(IO.fromOption(_)(ArchiveBusy()))
  def schedule(days: Int, hours: Int, actor: String): IO[ArchiveSchedule] =
    validate(days, hours) *> Storage(repository.schedule(days, hours, actor))
  def disable: IO[Unit] = Storage(repository.disable)
