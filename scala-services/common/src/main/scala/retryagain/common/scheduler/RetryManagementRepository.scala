package retryagain.common.scheduler

import cats.effect.IO

import java.time.Instant
import java.util.UUID

trait RetryManagementRepository:
  def runningSchedulers(): IO[List[UUID]]
  def closeIneligible(schedulerId: UUID, now: Instant, limit: Int): IO[Int]
  def recoverLeases(schedulerId: UUID, now: Instant, limit: Int): IO[Int]
  def claimDue(schedulerId: UUID, now: Instant, limit: Int): IO[Int]
