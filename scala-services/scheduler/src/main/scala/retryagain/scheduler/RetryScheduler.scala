package retryagain.scheduler

import cats.effect.IO

import java.time.Instant
import java.util.UUID

trait RetryScheduler:
  def scheduleDue(schedulerId: UUID, now: Instant, limit: Int): IO[Int]
  def poll(now: Instant, limit: Int): IO[Int]
