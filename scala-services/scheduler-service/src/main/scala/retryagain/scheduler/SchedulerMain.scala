package retryagain.scheduler

import cats.effect.IO
import cats.effect.IOApp
import com.typesafe.config.ConfigFactory
import retryagain.common.database.DatabasePool

import scala.concurrent.duration.*

object SchedulerMain extends IOApp.Simple:
  def run: IO[Unit] = IO.blocking(ConfigFactory.load().getConfig("retryagain.scheduler")).flatMap { config =>
    val limit         = config.getInt("batch-size")
    val retentionDays = config.getInt("retention-days")
    require(retentionDays >= 0)
    val interval = config.getDuration("poll-interval").toMillis.millis
    require(limit > 0 && interval.toMillis > 0)
    DatabasePool.resource(config.getConfig("database")).use { pool =>
      val workers = new SchedulerRegistryDefault:
        override lazy val dataSource = pool
      val cleanup =
        if retentionDays == 0 then IO.never[Unit]
        else
          val sweep = IO.realTimeInstant
            .flatMap(now => workers.retention.redactResolved(now.minusSeconds(retentionDays.toLong * 86400), limit))
            .void
            .handleErrorWith(error => IO.println(s"Retention failed: ${error.getClass.getSimpleName}"))
          (sweep *> IO.sleep(1.minute)).foreverM
      val tick = IO.realTimeInstant
        .flatMap(workers.scheduler.poll(_, limit))
        .void
        .handleErrorWith(error => IO.println(s"Scheduler poll failed: ${error.getClass.getSimpleName}"))
      retryagain.messaging.KafkaExecutionPublisherDefault
        .resource(
          config.getString("kafka.servers"),
          config.getString("kafka.topic"),
          config.getConfig("kafka")
        )
        .use { publisher =>
          val send = workers
            .relay(publisher)
            .publishNext
            .flatMap(sent => if sent then IO.unit else IO.sleep(interval))
            .handleErrorWith(error =>
              IO.println(s"Publication failed: ${error.getClass.getSimpleName}") *> IO.sleep(interval)
            )
          IO.both(cleanup, IO.both((tick *> IO.sleep(interval)).foreverM, send.foreverM)).void
        }
    }
  }
