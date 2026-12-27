package retryagain.common

import cats.effect.IO
import retryagain.domain.Scope
import retryagain.smithy.api.recovery.*

import java.util.UUID

final case class OperatorAction(actor: String, reason: String)

trait RecoveryRepository:
  def find(scope: Scope, id: UUID): IO[Option[RecoveryDetail]]
  def search(scope: Scope, correlationId: String): IO[List[RecoverySummary]]
  def audit(scope: Scope): IO[List[AuditEntry]]
  def setPaused(scope: Scope, paused: Boolean, action: OperatorAction): IO[Unit]
  def replay(scope: Scope, id: UUID, expectedRevision: Long, action: OperatorAction): IO[Unit]
  def metrics: IO[OperationalMetrics]
  def dashboard(filter: DashboardFilter): IO[Dashboard]

final case class DashboardFilter(
    service: Option[String],
    group: Option[String],
    search: Option[String],
    state: Option[String],
    offset: Int
)
