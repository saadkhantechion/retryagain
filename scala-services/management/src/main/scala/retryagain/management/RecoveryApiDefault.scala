package retryagain.management

import cats.effect.IO
import cats.effect.IOLocal
import retryagain.common.OperatorAction
import retryagain.common.RecoveryService
import retryagain.domain.Scope
import retryagain.smithy.api.receiver.ScopeName
import retryagain.smithy.api.receiver.StorageFailure
import retryagain.smithy.api.recovery.*

import java.util.UUID

trait RecoveryApiDefault extends RecoveryApi[IO]:
  lazy val service: RecoveryService
  lazy val subject: IOLocal[Option[String]]

  private def action(reason: String): IO[OperatorAction] =
    subject.get.flatMap(IO.fromOption(_)(StorageFailure())).map(OperatorAction(_, reason))

  def getRecovery(serviceName: ScopeName, groupName: ScopeName, id: UUID): IO[RecoveryDetail] =
    service.find(Scope(serviceName.value, groupName.value), id)

  def searchRecovery(serviceName: ScopeName, groupName: ScopeName, correlationId: String): IO[RecoveryMatches] =
    service.search(Scope(serviceName.value, groupName.value), correlationId)

  def getRecoveryAudit(serviceName: ScopeName, groupName: ScopeName): IO[AuditHistory] =
    service.audit(Scope(serviceName.value, groupName.value))

  def pauseGroup(serviceName: ScopeName, groupName: ScopeName, reason: String): IO[Unit] =
    action(reason).flatMap(service.setPaused(Scope(serviceName.value, groupName.value), true, _))

  def resumeGroup(serviceName: ScopeName, groupName: ScopeName, reason: String): IO[Unit] =
    action(reason).flatMap(service.setPaused(Scope(serviceName.value, groupName.value), false, _))

  def replayTransaction(
      serviceName: ScopeName,
      groupName: ScopeName,
      id: UUID,
      reason: String,
      expectedRevision: Long
  ): IO[Unit] =
    action(reason).flatMap(service.replay(Scope(serviceName.value, groupName.value), id, expectedRevision, _))

  def getOperationalMetrics(): IO[OperationalMetrics] = service.metrics

  def getDashboard(
      service: Option[String],
      group: Option[String],
      search: Option[String],
      state: Option[String],
      offset: Option[Int]
  ): IO[Dashboard] =
    this.service.dashboard(retryagain.common.DashboardFilter(service, group, search, state, offset.getOrElse(0)))
