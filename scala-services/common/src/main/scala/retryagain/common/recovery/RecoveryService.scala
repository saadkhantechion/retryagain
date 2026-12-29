package retryagain.common.recovery

import cats.effect.IO
import retryagain.domain.Scope
import retryagain.smithy.api.recovery.*

import java.util.UUID

trait RecoveryService:
  def find(scope: Scope, id: UUID, includePayload: Boolean): IO[RecoveryDetail]
  def search(scope: Scope, correlationId: String): IO[RecoveryMatches]
  def audit(scope: Scope): IO[AuditHistory]
  def setPaused(scope: Scope, paused: Boolean, action: OperatorAction): IO[Unit]
  def intervene(command: Intervention, scope: Scope, id: UUID, expectedRevision: Long, action: OperatorAction): IO[Unit]
  def metrics: IO[OperationalMetrics]
  def report(fromDate: String, untilDate: String, service: Option[String], group: Option[String]): IO[RecoveryReport]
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
