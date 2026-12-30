package retryagain.common.scheduler

import cats.effect.IO
import retryagain.smithy.api.policy.PolicyNotFound
import retryagain.smithy.api.receiver.StorageFailure
import retryagain.smithy.api.scheduler.*

import java.sql.SQLException
import java.util.UUID

trait SchedulerServiceDefault extends SchedulerService:
  lazy val repository: SchedulerRepository

  private def storage[A](op: IO[A]): IO[A] = op.adaptError {
    case ex: SQLException if ex.getSQLState == "23505" => SchedulerConflict()
    case ex: SchedulerNotFound                         => ex
    case ex: PolicyNotFound                            => ex
    case ex: SchedulerConflict                         => ex
    case _                                             => StorageFailure()
  }

  def createScheduler(definition: SchedulerDefinition): IO[SchedulerResult] =
    IO.raiseWhen(definition.name.isBlank)(InvalidScheduler()) *> storage(repository.create(definition.name))

  def getScheduler(id: UUID): IO[SchedulerResult] =
    storage(repository.find(id)).flatMap(IO.fromOption(_)(SchedulerNotFound()))

  def listSchedulers(): IO[ListSchedulersResult] =
    storage(repository.list()).map(ListSchedulersResult(_))

  def updateScheduler(id: UUID, definition: SchedulerDefinition): IO[SchedulerResult] =
    IO.raiseWhen(definition.name.isBlank)(InvalidScheduler()) *>
      storage(repository.update(id, definition.name)).flatMap(IO.fromOption(_)(SchedulerNotFound()))

  def deleteScheduler(id: UUID): IO[Unit] =
    storage(repository.delete(id)).flatMap(deleted => IO.raiseUnless(deleted)(SchedulerNotFound()))

  def setSchedulerPolicies(id: UUID, definition: SchedulerPolicies): IO[SchedulerResult] =
    val refs = definition.policies
    val invalid = refs.distinct.size != refs.size || refs.exists(p =>
      p.transactionServiceName.value.isBlank || p.transactionGroupName.value.isBlank
    )
    IO.raiseWhen(invalid)(InvalidScheduler()) *> storage(repository.setPolicies(id, refs))

  def setRunning(id: UUID, running: Boolean): IO[Unit] =
    storage(repository.setRunning(id, running)).flatMap(found => IO.raiseUnless(found)(SchedulerNotFound()))
