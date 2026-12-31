package retryagain.management

import cats.effect.{IO, IOLocal}
import retryagain.common.purge.PurgeService
import retryagain.smithy.api.purge.*
import retryagain.smithy.api.archive.ArchiveRun
import retryagain.smithy.api.receiver.StorageFailure

trait PurgeApiDefault extends PurgeApi[IO]:
  lazy val service: PurgeService
  lazy val subject: IOLocal[Option[String]]
  private def actor = subject.get.flatMap(IO.fromOption(_)(StorageFailure()))
  def getPurgePolicy(): IO[PurgePolicy] = service.policy
  def setPurgePolicy(retentionDays: Int, enabled: Boolean): IO[PurgePolicy] =
    actor.flatMap(service.save(retentionDays, enabled, _))
  def previewPurge(): IO[PurgePreview] = actor.flatMap(service.preview)
  def startPurge(token: String, confirmation: String): IO[ArchiveRun] =
    actor.flatMap(service.start(token, confirmation, _))
