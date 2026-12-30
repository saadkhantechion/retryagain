package retryagain.management

import cats.effect.IO
import cats.effect.IOLocal
import retryagain.common.recovery.OperatorAction
import retryagain.common.recovery.RecoveryService
import retryagain.domain.Scope
import retryagain.smithy.api.receiver.ScopeName
import retryagain.smithy.api.receiver.StorageFailure
import retryagain.smithy.api.recovery.*

import java.util.UUID

trait RecoveryApiDefault extends RecoveryApi[IO]:
  lazy val service: RecoveryService
  lazy val permissions: IOLocal[Set[String]]
  lazy val subject: IOLocal[Option[String]]

  private def action(reason: String): IO[OperatorAction] =
    subject.get.flatMap(IO.fromOption(_)(StorageFailure())).map(OperatorAction(_, reason))

  def getRecovery(
      serviceName: ScopeName,
      groupName: ScopeName,
      id: UUID,
      includePayload: Option[Boolean]
  ): IO[RecoveryDetail] =
    permissions.get.flatMap { allowed =>
      service.find(
        Scope(serviceName.value, groupName.value),
        id,
        includePayload.contains(true) && allowed.contains("write")
      )
    }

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
    action(reason).flatMap(
      service.intervene(
        retryagain.common.recovery.Intervention.REPLAY,
        Scope(serviceName.value, groupName.value),
        id,
        expectedRevision,
        _
      )
    )

  def quarantineTransaction(
      serviceName: ScopeName,
      groupName: ScopeName,
      id: UUID,
      reason: String,
      expectedRevision: Long
  ): IO[Unit] =
    action(reason).flatMap(
      service.intervene(
        retryagain.common.recovery.Intervention.QUARANTINE,
        Scope(serviceName.value, groupName.value),
        id,
        expectedRevision,
        _
      )
    )

  def releaseTransaction(
      serviceName: ScopeName,
      groupName: ScopeName,
      id: UUID,
      reason: String,
      expectedRevision: Long
  ): IO[Unit] =
    action(reason).flatMap(
      service.intervene(
        retryagain.common.recovery.Intervention.RELEASE,
        Scope(serviceName.value, groupName.value),
        id,
        expectedRevision,
        _
      )
    )

  def overrideExpiryTransaction(
      serviceName: ScopeName,
      groupName: ScopeName,
      id: UUID,
      reason: String,
      expectedRevision: Long
  ): IO[Unit] =
    action(reason).flatMap(
      service.intervene(
        retryagain.common.recovery.Intervention.OVERRIDE_EXPIRY,
        Scope(serviceName.value, groupName.value),
        id,
        expectedRevision,
        _
      )
    )

  def getOperationalMetrics(): IO[OperationalMetrics] = service.metrics

  def getRecoveryReport(
      fromDate: String,
      untilDate: String,
      service: Option[String],
      group: Option[String]
  ): IO[RecoveryReport] =
    this.service.report(fromDate, untilDate, service, group)

  def getDashboard(
      service: Option[String],
      group: Option[String],
      search: Option[String],
      state: Option[String],
      failureCode: Option[String],
      dateField: Option[String],
      fromTime: Option[String],
      toTime: Option[String],
      minAttempts: Option[Int],
      maxAttempts: Option[Int],
      offset: Option[Int]
  ): IO[Dashboard] =
    this.service.dashboard(
      RecoveryFilter(service, group, search, state, failureCode, dateField, fromTime, toTime, minAttempts, maxAttempts),
      offset.getOrElse(0)
    )

  def previewBulkRetry(
      filters: RecoveryFilter,
      allMatching: Boolean,
      selected: Option[List[SelectedRetry]]
  ): IO[BulkPreview] =
    subject.get.flatMap(IO.fromOption(_)(StorageFailure())).flatMap(service.preview(filters, allMatching, selected, _))

  def confirmBulkRetry(
      previewId: UUID,
      reason: String,
      batchSize: Option[Int],
      delayMillis: Option[Int]
  ): IO[BulkResult] =
    action(reason).flatMap(service.confirm(previewId, _, batchSize.getOrElse(500), delayMillis.getOrElse(250)))

  def listBulkOperations(offset: Option[Int]): IO[BulkPage] = service.operations(offset.getOrElse(0))
  def getBulkOperation(operationId: UUID, offset: Option[Int]): IO[BulkDetail] =
    service.operation(operationId, offset.getOrElse(0))
  def controlBulkOperation(operationId: UUID, command: String, revision: Long, reason: String): IO[BulkResult] =
    action(reason).flatMap(service.control(operationId, command, revision, _))
  def listDeadLetters(offset: Option[Int]): IO[DeadLetterPage] = service.letters(offset.getOrElse(0))
  def redriveDeadLetter(letterId: UUID, reason: String): IO[Unit] =
    action(reason).flatMap(service.redrive(letterId, _))
