package retryagain.scheduler

import cats.effect.IO
import retryagain.common.scheduler.RetryManagementService

import java.time.Instant
import java.util.UUID

trait RetrySchedulerDefault extends PolicyScheduler:
  lazy val service: RetryManagementService
  def scheduleDue(schedulerId: UUID, now: Instant, limit: Int): IO[Int] =
    service.scheduleDue(schedulerId, now, limit)

  def poll(now: Instant, limit: Int): IO[Int] =
    service
      .runningSchedulers()
      .flatMap(ids =>
        ids.foldLeft(IO.pure(0))((total, id) => total.flatMap(n => scheduleDue(id, now, limit).map(_ + n)))
      )
