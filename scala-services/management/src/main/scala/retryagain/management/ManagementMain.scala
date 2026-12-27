package retryagain.management

import cats.effect.IO
import cats.effect.IOApp
import cats.effect.Resource
import com.comcast.ip4s.*
import com.typesafe.config.ConfigFactory
import org.http4s.ember.server.EmberServerBuilder
import retryagain.common.{ArchiveWorker, DatabasePool, WorkerTenants}
import scala.concurrent.duration.*

object ManagementMain extends IOApp.Simple:
  def run: IO[Unit] =
    val server = for
      settings <- Resource.eval(IO.blocking(ConfigFactory.load().getConfig("retryagain.management")))
      pool     <- DatabasePool.resource(settings.getConfig("database"))
      scope    <- Resource.eval(retryagain.common.RequestTenant.create)
      registry = new ManagementRegistryDefault:
        override lazy val requestTenant = scope
        override lazy val dataSource    = pool
      limit    = settings.getInt("archive.batch-size")
      interval = settings.getDuration("archive.poll-interval").toMillis.millis
      _ <- Resource.eval(IO(require(limit > 0 && limit <= 1000 && interval.toMillis > 0)))
      worker = new ArchiveWorker(WorkerTenants.configured(pool), registry.archiveBatchRepository)
      _      <- worker.run(limit, interval).background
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
