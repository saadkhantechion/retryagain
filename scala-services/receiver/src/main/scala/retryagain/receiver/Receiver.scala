package retryagain.receiver

import cats.effect.{IO, IOApp, IOLocal, Resource}
import com.comcast.ip4s.*
import com.zaxxer.hikari.{HikariConfig, HikariDataSource}
import org.http4s.ember.server.EmberServerBuilder
import retryagain.contracts.OriginalJson

object Receiver extends IOApp.Simple:
  private val database = Resource.fromAutoCloseable(IO.blocking {
    val config = new HikariConfig()
    config.setJdbcUrl("jdbc:postgresql://db/postgres")
    config.setUsername("postgres")
    config.setPassword(sys.env("POSTGRES_PASSWORD"))
    config.setMaximumPoolSize(8)
    new HikariDataSource(config)
  })

  def run: IO[Unit] =
    val server = for
      pool <- database
      body <- Resource.eval(IOLocal(Option.empty[OriginalJson]))
      registry = new RegistryDefault:
        override lazy val dataSource = pool
        override lazy val requestBody = body
      _ <- Resource.eval(IO.blocking(registry.migrator.migrate()))
      app <- registry.http.app
      server <- EmberServerBuilder.default[IO].withHost(ipv4"0.0.0.0")
        .withPort(port"8080").withHttpApp(app).build
    yield server
    server.useForever
