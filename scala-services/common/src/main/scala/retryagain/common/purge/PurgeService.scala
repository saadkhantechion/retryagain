package retryagain.common.purge

import cats.effect.IO
import retryagain.smithy.api.archive.ArchiveRun
import retryagain.smithy.api.purge.*

trait PurgeService:
  def policy: IO[PurgePolicy]
  def save(days: Int, enabled: Boolean, actor: String): IO[PurgePolicy]
  def preview(actor: String): IO[PurgePreview]
  def start(token: String, confirmation: String, actor: String): IO[ArchiveRun]
