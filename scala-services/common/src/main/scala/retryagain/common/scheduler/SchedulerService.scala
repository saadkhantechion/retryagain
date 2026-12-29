package retryagain.common.scheduler

import cats.effect.IO
import retryagain.smithy.api.scheduler.*

import java.util.UUID

trait SchedulerService:
  def createScheduler(definition: SchedulerDefinition): IO[SchedulerResult]
  def getScheduler(id: UUID): IO[SchedulerResult]
  def listSchedulers(): IO[ListSchedulersResult]
  def updateScheduler(id: UUID, definition: SchedulerDefinition): IO[SchedulerResult]
  def deleteScheduler(id: UUID): IO[Unit]
  def setSchedulerPolicies(id: UUID, definition: SchedulerPolicies): IO[SchedulerResult]
  def setRunning(id: UUID, running: Boolean): IO[Unit]
