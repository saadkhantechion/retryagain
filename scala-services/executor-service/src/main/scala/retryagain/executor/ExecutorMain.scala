package retryagain.executor

import cats.effect.IO
import cats.effect.IOApp
import cats.effect.Resource
import com.typesafe.config.ConfigFactory
import retryagain.common.database.DatabasePool
import retryagain.messaging.KafkaExecutionConsumerDefault

import java.net.http.HttpClient
import java.time.Duration
import scala.concurrent.duration.*

object ExecutorMain extends IOApp.Simple:
  def run: IO[Unit] = IO.blocking(ConfigFactory.load().getConfig("retryagain.executor")).flatMap { config =>
    val resources = for
      pool <- DatabasePool.resource(config.getConfig("database"))
      client <- Resource
        .fromAutoCloseable(IO.blocking(HttpClient.newBuilder().connectTimeout(Duration.ofSeconds(5)).build()))
    yield (pool, client)
    resources.use { (pool, client) =>
      val callbacks = new CallbackClientDefault:
        override lazy val http         = client
        override lazy val destinations = config.getConfig("destinations")
      val registry = new ExecutorRegistryDefault:
        override lazy val dataSource     = pool
        override lazy val callbackClient = callbacks
      val executor = registry.executor
      val consumer = new KafkaExecutionConsumerDefault:
        override lazy val security = config.getConfig("kafka")
        override lazy val servers  = config.getString("kafka.servers")
        override lazy val group    = config.getString("kafka.group")
        override lazy val topic    = config.getString("kafka.topic")
      consumer
        .consume(executor.execute)
        .handleErrorWith { error =>
          IO.println(s"Restarting consumer after ${error.getClass.getSimpleName}") *> IO.sleep(2.seconds)
        }
        .foreverM
    }
  }
