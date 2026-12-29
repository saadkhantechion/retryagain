package retryagain.management

import cats.effect.IO
import retryagain.common.scheduler.SchedulerService
import retryagain.smithy.api.scheduler.SchedulerControlApi

import java.util.UUID

trait SchedulerControlApiDefault extends SchedulerControlApi[IO]:
  lazy val service: SchedulerService
  def startScheduler(id: UUID): IO[Unit] = service.setRunning(id, true)
  def stopScheduler(id: UUID): IO[Unit]  = service.setRunning(id, false)
