package retryagain.common.purge

import cats.effect.IO
import retryagain.common.database.Storage
import retryagain.smithy.api.archive.ArchiveRun
import retryagain.smithy.api.purge.*
import java.util.UUID

trait PurgeServiceDefault extends PurgeService:
  lazy val repository: PurgeRepository
  def schedule(days: Int, enabled: Boolean): IO[Unit]
  def dispatch(id: UUID): IO[Unit]
  def policy: IO[PurgePolicy] = Storage(repository.policy)
  def save(days: Int, enabled: Boolean, actor: String): IO[PurgePolicy] =
    IO.raiseUnless(days >= 1 && days <= 36500)(InvalidPurgeRequest()) *>
      Storage {
        // Disable the database gate before changing the remote schedule. A failed update stays safe.
        repository.save(days, false, actor).flatMap { paused =>
          schedule(days, enabled) *> (if enabled then repository.save(days, true, actor) else IO.pure(paused))
        }
      }
  def preview(actor: String): IO[PurgePreview] = Storage(repository.preview(actor))
  def start(token: String, confirmation: String, actor: String): IO[ArchiveRun] =
    IO.raiseUnless(confirmation == "PURGE")(InvalidPurgeRequest()) *>
      repository.enqueue(token, actor).flatTap { run =>
        Storage(dispatch(run.id).onError { case _ => repository.rejected(run.id) })
      }
