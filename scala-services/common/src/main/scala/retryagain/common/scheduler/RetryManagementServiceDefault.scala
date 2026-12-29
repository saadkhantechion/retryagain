package retryagain.common.scheduler

import cats.effect.IO

import java.time.Instant
import java.util.UUID

trait RetryManagementServiceDefault extends RetryManagementService:
  lazy val repository: RetryManagementRepository

  def runningSchedulers(): IO[List[UUID]] = repository.runningSchedulers()

  def closeIneligible(schedulerId: UUID, now: Instant, limit: Int): IO[Int] =
    repository.closeIneligible(schedulerId, now, limit)

  def scheduleDue(schedulerId: UUID, now: Instant, limit: Int): IO[Int] =
    repository.recoverLeases(schedulerId, now, limit) *>
      closeIneligible(schedulerId, now, limit) *>
      repository.claimDue(schedulerId, now, limit)
