package retryagain.common.recovery

import retryagain.common.database.Storage

import cats.effect.IO
import retryagain.domain.Scope
import retryagain.smithy.api.receiver.StorageFailure
import retryagain.smithy.api.recovery.*

import java.util.UUID

trait RecoveryServiceDefault extends RecoveryService:
  lazy val repository: RecoveryRepository

  private def change[A](action: OperatorAction)(run: OperatorAction => IO[A]): IO[A] =
    val reason = action.reason.strip()
    IO.raiseWhen(reason.isBlank || reason.length > 500 || action.actor.isBlank)(InvalidRecoveryRequest()) *>
      run(action.copy(reason = reason)).adaptError {
        case e: RecoveryNotFound => e
        case e: RecoveryConflict => e
        case _                   => StorageFailure()
      }

  def find(scope: Scope, id: UUID, includePayload: Boolean): IO[RecoveryDetail] =
    Storage(repository.find(scope, id, includePayload)).flatMap(IO.fromOption(_)(RecoveryNotFound()))

  def search(scope: Scope, correlationId: String): IO[RecoveryMatches] =
    IO.raiseWhen(correlationId.isBlank)(InvalidRecoveryRequest()) *>
      Storage(repository.search(scope, correlationId)).map(RecoveryMatches(_))

  def audit(scope: Scope): IO[AuditHistory] = Storage(repository.audit(scope)).map(AuditHistory(_))

  def setPaused(scope: Scope, paused: Boolean, action: OperatorAction): IO[Unit] =
    change(action)(repository.setPaused(scope, paused, _))

  def intervene(
      command: Intervention,
      scope: Scope,
      id: UUID,
      expectedRevision: Long,
      action: OperatorAction
  ): IO[Unit] =
    IO.raiseWhen(expectedRevision < 0)(InvalidRecoveryRequest()) *>
      change(action)(repository.intervene(command, scope, id, expectedRevision, _))

  def metrics: IO[OperationalMetrics] = Storage(repository.metrics)

  private def validate(filter: RecoveryFilter): IO[Unit] =
    val states =
      Set("BACKLOG", "QUARANTINED", "MANUAL", "PENDING", "QUEUED", "EXECUTING", "EXHAUSTED", "EXPIRED", "RESOLVED")
    IO {
      val start = filter.fromTime.map(java.time.Instant.parse)
      val end   = filter.toTime.map(java.time.Instant.parse)
      require(start.forall(a => end.forall(b => a.isBefore(b))))
      require(filter.dateField.forall(Set("occurred", "attempted")))
      require(filter.state.forall(states.contains))
      require(filter.minAttempts.getOrElse(0) >= 0)
      require(filter.maxAttempts.forall(_ >= filter.minAttempts.getOrElse(0)))
    }.adaptError { case _: Exception => InvalidRecoveryRequest() }

  def report(fromDate: String, untilDate: String, service: Option[String], group: Option[String]): IO[RecoveryReport] =
    IO {
      val start = java.time.LocalDate.parse(fromDate)
      val end   = java.time.LocalDate.parse(untilDate)
      require(
        start.getYear >= 1 && end.getYear <= 9999 && start.isBefore(end) && end.toEpochDay - start.toEpochDay <= 366
      )
      require(service.forall(_.trim.nonEmpty) && group.forall(_.trim.nonEmpty))
      (start, end)
    }.adaptError { case _: Exception => InvalidRecoveryRequest() }
      .flatMap { case (start, end) => Storage(repository.report(start, end, service, group)) }

  def dashboard(filter: RecoveryFilter, offset: Int): IO[Dashboard] =
    validate(filter) *> IO.raiseWhen(offset < 0)(InvalidRecoveryRequest()) *>
      Storage(repository.dashboard(filter, offset))

  def preview(
      filter: RecoveryFilter,
      allMatching: Boolean,
      selected: Option[List[SelectedRetry]],
      actor: String
  ): IO[BulkPreview] =
    val valid = if allMatching then selected.isEmpty else selected.exists(_.nonEmpty)
    validate(filter) *> IO.raiseUnless(valid)(InvalidRecoveryRequest()) *>
      Storage(repository.preview(filter, allMatching, selected, actor))

  def confirm(id: UUID, action: OperatorAction, size: Int, delay: Int): IO[BulkResult] =
    IO.raiseUnless(size >= 1 && size <= 1000 && delay >= 0 && delay <= 60000)(InvalidRecoveryRequest()) *>
      change(action)(repository.confirm(id, _, size, delay))

  private def page[A](offset: Int, read: IO[A]): IO[A] =
    IO.raiseWhen(offset < 0)(InvalidRecoveryRequest()) *> read.adaptError {
      case e: RecoveryNotFound => e
      case _                   => StorageFailure()
    }

  def operations(offset: Int): IO[BulkPage]            = page(offset, repository.operations(offset))
  def operation(id: UUID, offset: Int): IO[BulkDetail] = page(offset, repository.operation(id, offset))
  def control(id: UUID, command: String, revision: Long, action: OperatorAction): IO[BulkResult] =
    IO.raiseUnless(Set("PAUSE", "RESUME", "CANCEL").contains(command))(InvalidRecoveryRequest()) *>
      change(action)(repository.control(id, command, revision, _))
  def letters(offset: Int): IO[DeadLetterPage]            = page(offset, repository.letters(offset))
  def redrive(id: UUID, action: OperatorAction): IO[Unit] = change(action)(repository.redrive(id, _))
