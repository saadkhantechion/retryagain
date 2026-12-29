package retryagain.common.scheduler

import cats.effect.IO

import java.time.Instant
import java.util.UUID

trait RetryManagementService:
  def runningSchedulers(): IO[List[UUID]]
  def closeIneligible(schedulerId: UUID, now: Instant, limit: Int): IO[Int]
  def scheduleDue(schedulerId: UUID, now: Instant, limit: Int): IO[Int]
