package retryagain.archive

import cats.effect.{IO, IOApp}
import com.typesafe.config.ConfigFactory
import retryagain.common.database.DatabasePool
import scala.concurrent.duration.*

object ArchiveMain extends IOApp.Simple:
  def run: IO[Unit] = IO.blocking(ConfigFactory.load().getConfig("retryagain.archive")).flatMap { settings =>
    val limit    = settings.getInt("batch-size")
    val interval = settings.getDuration("poll-interval").toMillis.millis
    require(limit > 0 && limit <= 1000 && interval.toMillis > 0)
    DatabasePool.resource(settings.getConfig("database")).use { pool =>
      val registry = new ArchiveRegistryDefault:
        override lazy val dataSource = pool
      registry.worker.run(limit, interval)
    }
  }
