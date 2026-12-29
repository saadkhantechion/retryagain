package retryagain.receiver

import cats.effect.IO
import cats.effect.IOApp
import cats.effect.IOLocal
import cats.effect.Resource
import com.comcast.ip4s.*
import com.typesafe.config.ConfigFactory
import org.http4s.ember.server.EmberServerBuilder
import retryagain.common.database.DatabasePool
import retryagain.contracts.OriginalJson
import retryagain.messaging.{IngressTopics, IngressWriter, IngressWriterDefault}

object ReceiverMain extends IOApp.Simple:
  def run: IO[Unit] =
    val server = for
      config <- Resource.eval(IO.blocking(ConfigFactory.load()))
      settings = config.getConfig("retryagain.receiver")
      kafka    = config.getConfig("retryagain.ingress")
      publisher <-
        if settings.getBoolean("publish-kafka") then
          IngressWriterDefault.resource(kafka).map(writer => Option(IngressTopics.load(kafka) -> writer))
        else Resource.pure[IO, Option[(IngressTopics, IngressWriter)]](None)
      pool <- DatabasePool.resource(settings.getConfig("database"))
      body <- Resource.eval(IOLocal(Option.empty[OriginalJson]))
      registry = new ReceiverRegistryDefault:
        override lazy val ingress     = publisher
        override lazy val dataSource  = pool
        override lazy val requestBody = body
      app <- registry.http.app
      server <- EmberServerBuilder
        .default[IO]
        .withHost(ipv4"0.0.0.0")
        .withPort(port"8080")
        .withHttpApp(app)
        .build
    yield server
    server.useForever
