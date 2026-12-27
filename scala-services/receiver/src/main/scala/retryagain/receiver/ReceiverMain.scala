package retryagain.receiver

import cats.effect.IO
import cats.effect.IOApp
import cats.effect.IOLocal
import cats.effect.Resource
import com.comcast.ip4s.*
import com.typesafe.config.ConfigFactory
import org.http4s.ember.server.EmberServerBuilder
import retryagain.common.DatabasePool
import retryagain.contracts.OriginalJson

object ReceiverMain extends IOApp.Simple:
  def run: IO[Unit] =
    val server = for
      settings <- Resource.eval(IO.blocking(ConfigFactory.load().getConfig("retryagain.receiver")))
      pool     <- DatabasePool.resource(settings.getConfig("database"))
      body     <- Resource.eval(IOLocal(Option.empty[OriginalJson]))
      scope    <- Resource.eval(retryagain.common.RequestTenant.create)
      registry = new ReceiverRegistryDefault:
        override lazy val requestTenant = scope
        override lazy val dataSource    = pool
        override lazy val requestBody   = body
      app <- registry.http.app
      server <- EmberServerBuilder
        .default[IO]
        .withHost(ipv4"0.0.0.0")
        .withPort(port"8080")
        .withHttpApp(app)
        .build
    yield server
    server.useForever
