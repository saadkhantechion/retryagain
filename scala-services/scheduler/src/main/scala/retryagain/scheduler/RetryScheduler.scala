package retryagain.scheduler

import cats.effect.IO
import retryagain.domain.Scope

import java.time.Instant

trait RetryScheduler:
  /** Claim eligible attempts and enqueue their references in the same transaction. */
  def scheduleDue(scope: Scope, now: Instant, limit: Int): IO[Int]
