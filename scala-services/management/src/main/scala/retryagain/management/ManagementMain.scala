package retryagain.management

import cats.effect.IO
import cats.effect.IOApp
import cats.effect.Resource
import com.comcast.ip4s.*
import com.typesafe.config.ConfigFactory
import org.http4s.ember.server.EmberServerBuilder
import retryagain.common.DatabasePool

object ManagementMain extends IOApp.Simple:
  def run: IO[Unit] =
    val server = for
      settings <- Resource.eval(IO.blocking(ConfigFactory.load().getConfig("retryagain.management")))
      pool     <- DatabasePool.resource(settings.getConfig("database"))
      registry = new ManagementRegistryDefault:
        override lazy val dataSource = pool
      routes <- registry.routes
      http <- EmberServerBuilder
        .default[IO]
        .withHost(ipv4"0.0.0.0")
        .withPort(port"8081")
        .withHttpApp(routes.orNotFound)
        .build
    yield http
    server.useForever
