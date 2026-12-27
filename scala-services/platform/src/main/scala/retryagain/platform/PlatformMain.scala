package retryagain.platform

import cats.effect.IO
import cats.effect.IOApp
import cats.effect.Resource
import com.comcast.ip4s.*
import com.typesafe.config.ConfigFactory
import org.http4s.ember.server.EmberServerBuilder
import retryagain.common.DatabasePool

object PlatformMain extends IOApp.Simple:
  def run: IO[Unit] =
    val server = for
      settings <- Resource.eval(IO.blocking(ConfigFactory.load().getConfig("retryagain.platform")))
      pool     <- DatabasePool.resource(settings.getConfig("database"))
      registry = new PlatformRegistryDefault:
        override lazy val dataSource = pool
      routes <- registry.routes
      http <- EmberServerBuilder
        .default[IO]
        .withHost(ipv4"0.0.0.0")
        .withPort(port"8083")
        .withHttpApp(org.http4s.HttpApp[IO] { request =>
          if request.method == org.http4s.Method.GET && request.uri.path.renderString == "/health" then
            IO.pure(org.http4s.Response[IO](org.http4s.Status.Ok))
          else routes.orNotFound(request)
        })
        .build
    yield http
    server.useForever
