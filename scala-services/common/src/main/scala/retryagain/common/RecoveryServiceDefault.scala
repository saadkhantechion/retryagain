package retryagain.common

import cats.effect.IO
import retryagain.domain.Scope
import retryagain.smithy.api.receiver.StorageFailure
import retryagain.smithy.api.recovery.*

import java.util.UUID

trait RecoveryServiceDefault extends RecoveryService:
  lazy val repository: RecoveryRepository

  private def change(action: OperatorAction)(run: OperatorAction => IO[Unit]): IO[Unit] =
    val reason = action.reason.strip()
    IO.raiseWhen(reason.isBlank || reason.length > 500 || action.actor.isBlank)(InvalidRecoveryRequest()) *>
      run(action.copy(reason = reason)).adaptError {
        case e: RecoveryNotFound => e
        case e: RecoveryConflict => e
        case _                   => StorageFailure()
      }

  def find(scope: Scope, id: UUID): IO[RecoveryDetail] =
    Storage(repository.find(scope, id)).flatMap(IO.fromOption(_)(RecoveryNotFound()))

  def search(scope: Scope, correlationId: String): IO[RecoveryMatches] =
    IO.raiseWhen(correlationId.isBlank)(InvalidRecoveryRequest()) *>
      Storage(repository.search(scope, correlationId)).map(RecoveryMatches(_))

  def audit(scope: Scope): IO[AuditHistory] = Storage(repository.audit(scope)).map(AuditHistory(_))

  def setPaused(scope: Scope, paused: Boolean, action: OperatorAction): IO[Unit] =
    change(action)(repository.setPaused(scope, paused, _))

  def replay(scope: Scope, id: UUID, expectedRevision: Long, action: OperatorAction): IO[Unit] =
    IO.raiseWhen(expectedRevision < 0)(InvalidRecoveryRequest()) *>
      change(action)(repository.replay(scope, id, expectedRevision, _))

  def metrics: IO[OperationalMetrics] = Storage(repository.metrics)

  def dashboard(filter: DashboardFilter): IO[Dashboard] =
    val states = Set("BACKLOG", "PENDING", "QUEUED", "EXECUTING", "EXHAUSTED", "EXPIRED", "RESOLVED")
    IO.raiseWhen(filter.offset < 0 || !filter.state.forall(states.contains))(InvalidRecoveryRequest()) *>
      Storage(repository.dashboard(filter))
