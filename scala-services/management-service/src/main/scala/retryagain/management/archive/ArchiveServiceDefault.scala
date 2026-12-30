package retryagain.management.archive

import retryagain.common.database.Storage

import cats.effect.IO
import retryagain.smithy.api.archive.*

trait ArchiveServiceDefault extends ArchiveService:
  lazy val remote: Option[ArchiveEventBridge]
  lazy val repository: ArchiveRepository

  private def validate(days: Int, hours: Int = 1): IO[Unit] =
    IO.raiseUnless(days >= 1 && days <= 36500 && hours >= 1 && hours <= 8760)(InvalidArchiveRequest())

  def status: IO[ArchiveStatus]              =
    Storage(repository.status.flatMap { status =>
      remote.fold(IO.pure(status))(_.get.map(schedule => status.copy(schedule = schedule)))
    })
  def preview(days: Int): IO[ArchivePreview] = validate(days) *> Storage(repository.preview(days))
  def start(days: Int, actor: String): IO[ArchiveRun] =
    validate(days) *> Storage(repository.enqueue(days, actor)).flatMap(IO.fromOption(_)(ArchiveBusy())).flatTap { run =>
      remote.fold(IO.unit)(client => Storage(client.invoke(run.id).onError { case _ => repository.dispatchFailed(run.id) }))
    }
  def schedule(days: Int, hours: Int, actor: String): IO[ArchiveSchedule] =
    validate(days, hours) *> Storage(remote.fold(repository.schedule(days, hours, actor))(_.put(days, hours)))
  def pause(paused: Boolean, actor: String): IO[ArchiveSchedule] =
    Storage(remote.fold(repository.pause(paused, actor))(_.pause(paused))).flatMap(IO.fromOption(_)(ArchiveScheduleMissing()))
  def disable: IO[Unit] = Storage(remote.fold(repository.disable)(_.delete))
