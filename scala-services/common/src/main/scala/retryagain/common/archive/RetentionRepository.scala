package retryagain.common.archive

import cats.effect.IO

import java.time.Instant

trait RetentionRepository:
  def redactResolved(cutoff: Instant, limit: Int): IO[Int]
