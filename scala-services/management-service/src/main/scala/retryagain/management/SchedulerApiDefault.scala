package retryagain.management

import cats.effect.IO
import retryagain.common.scheduler.SchedulerService
import retryagain.smithy.api.scheduler.*

import java.util.UUID

trait SchedulerApiDefault extends SchedulerApi[IO]:
  lazy val service: SchedulerService

  def createScheduler(definition: SchedulerDefinition): IO[SchedulerResult] =
    service.createScheduler(definition)

  def getScheduler(id: UUID): IO[SchedulerResult] =
    service.getScheduler(id)

  def listSchedulers(): IO[ListSchedulersResult] =
    service.listSchedulers()

  def updateScheduler(id: UUID, definition: SchedulerDefinition): IO[SchedulerResult] =
    service.updateScheduler(id, definition)

  def deleteScheduler(id: UUID): IO[Unit] =
    service.deleteScheduler(id)

  def setSchedulerPolicies(id: UUID, definition: SchedulerPolicies): IO[SchedulerResult] =
    service.setSchedulerPolicies(id, definition)
