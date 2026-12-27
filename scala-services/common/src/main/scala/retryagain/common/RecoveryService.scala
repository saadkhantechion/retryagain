package retryagain.common

import cats.effect.IO
import retryagain.domain.Scope
import retryagain.smithy.api.recovery.*

import java.util.UUID

trait RecoveryService:
  def find(scope: Scope, id: UUID): IO[RecoveryDetail]
  def search(scope: Scope, correlationId: String): IO[RecoveryMatches]
  def audit(scope: Scope): IO[AuditHistory]
  def setPaused(scope: Scope, paused: Boolean, action: OperatorAction): IO[Unit]
  def replay(scope: Scope, id: UUID, expectedRevision: Long, action: OperatorAction): IO[Unit]
  def metrics: IO[OperationalMetrics]
  def dashboard(filter: DashboardFilter): IO[Dashboard]
