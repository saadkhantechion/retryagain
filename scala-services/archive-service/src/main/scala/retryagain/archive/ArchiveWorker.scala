package retryagain.archive

import cats.effect.IO
import scala.concurrent.duration.FiniteDuration

trait ArchiveWorker:
  def poll(limit: Int): IO[Unit]
  def run(limit: Int, interval: FiniteDuration): IO[Unit]
