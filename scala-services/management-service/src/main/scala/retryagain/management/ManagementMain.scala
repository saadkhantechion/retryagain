package retryagain.management

import cats.effect.IO
import cats.effect.IOApp
import cats.effect.Resource
import com.comcast.ip4s.*
import com.typesafe.config.ConfigFactory
import org.http4s.ember.server.EmberServerBuilder
import retryagain.common.archive.ArchiveWorker
import retryagain.common.database.DatabasePool
import scala.concurrent.duration.*

object ManagementMain extends IOApp.Simple:
  def run: IO[Unit] =
    val server = for
      settings <- Resource.eval(IO.blocking(ConfigFactory.load().getConfig("retryagain.management")))
      pool     <- DatabasePool.resource(settings.getConfig("database"))
      registry = new ManagementRegistryDefault:
        override lazy val dataSource = pool
      limit    = settings.getInt("archive.batch-size")
      interval = settings.getDuration("archive.poll-interval").toMillis.millis
      _ <- Resource.eval(IO(require(limit > 0 && limit <= 1000 && interval.toMillis > 0)))
      worker = new ArchiveWorker(registry.archiveBatchRepository)
      _ <- worker.run(limit, interval).background
      alertInterval = settings.getDuration("alerts.poll-interval").toMillis.millis
      _ <- Resource.eval(IO(require(alertInterval >= 1.second)))
      client <- Resource.fromAutoCloseable(
        IO.blocking(java.net.http.HttpClient.newBuilder().connectTimeout(java.time.Duration.ofSeconds(5)).build())
      )
      sender = new retryagain.transport.CallbackSender:
        override lazy val http         = client
        override lazy val destinations = ConfigFactory.load().getConfig("retryagain.executor.destinations")
      alerts = new retryagain.common.alert.AlertWorker(registry.alertRepository, sender.notifyAlert)
      _      <- alerts.evaluate(alertInterval).background
      _      <- alerts.deliver.background
      routes <- registry.routes
      http <- EmberServerBuilder
        .default[IO]
        .withHost(ipv4"0.0.0.0")
        .withPort(port"8081")
        .withHttpApp(org.http4s.HttpApp[IO] { request =>
          if request.method == org.http4s.Method.GET && request.uri.path.renderString == "/health" then
            IO.pure(org.http4s.Response[IO](org.http4s.Status.Ok))
          else routes.orNotFound(request)
        })
        .build
    yield http
    server.useForever
