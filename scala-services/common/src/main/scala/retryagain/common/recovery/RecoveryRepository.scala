package retryagain.common.recovery

import cats.effect.IO
import retryagain.domain.Scope
import retryagain.smithy.api.recovery.*

import java.util.UUID

enum Intervention:
  case REPLAY, QUARANTINE, RELEASE, OVERRIDE_EXPIRY

final case class OperatorAction(actor: String, reason: String)

trait RecoveryRepository:
  def find(scope: Scope, id: UUID, includePayload: Boolean): IO[Option[RecoveryDetail]]
  def search(scope: Scope, correlationId: String): IO[List[RecoverySummary]]
  def audit(scope: Scope): IO[List[AuditEntry]]
  def setPaused(scope: Scope, paused: Boolean, action: OperatorAction): IO[Unit]
  def intervene(command: Intervention, scope: Scope, id: UUID, expectedRevision: Long, action: OperatorAction): IO[Unit]
  def metrics: IO[OperationalMetrics]
  def report(
      fromDate: java.time.LocalDate,
      untilDate: java.time.LocalDate,
      service: Option[String],
      group: Option[String]
  ): IO[RecoveryReport]
  def dashboard(filter: RecoveryFilter, offset: Int): IO[Dashboard]
  def preview(
      filter: RecoveryFilter,
      allMatching: Boolean,
      selected: Option[List[SelectedRetry]],
      actor: String
  ): IO[BulkPreview]
  def confirm(id: UUID, action: OperatorAction, size: Int, delay: Int): IO[BulkResult]
  def operations(offset: Int): IO[BulkPage]
  def operation(id: UUID, offset: Int): IO[BulkDetail]
  def control(id: UUID, command: String, revision: Long, action: OperatorAction): IO[BulkResult]
  def letters(offset: Int): IO[DeadLetterPage]
  def redrive(id: UUID, action: OperatorAction): IO[Unit]
