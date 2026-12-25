package retryagain.management

import cats.effect.{IO, IOApp, Resource}
import com.comcast.ip4s.*
import com.zaxxer.hikari.{HikariConfig, HikariDataSource}
import java.net.URI
import org.http4s.ember.server.EmberServerBuilder
import retryagain.migrator.FlywayMigrator

object Management extends IOApp.Simple:
  private def database(jdbcUrl: String, password: String) = Resource.fromAutoCloseable(IO.blocking {
    val config = new HikariConfig()
    config.setJdbcUrl(jdbcUrl)
    config.setUsername("postgres")
    config.setPassword(password)
    config.setMaximumPoolSize(8)
    new HikariDataSource(config)
  })

  def server(jdbcUrl: String, password: String, callbacks: Set[URI], demo: Boolean,
             host: Host, port: Port): Resource[IO, org.http4s.server.Server] =
    for
      pool <- database(jdbcUrl, password)
      migrator = new FlywayMigrator:
        override lazy val source = pool
        override lazy val includeDemo = demo
      _ <- Resource.eval(IO.blocking(migrator.migrate()))
      registry = new RegistryDefault:
        override lazy val dataSource = pool
        override lazy val allowedCallbacks = callbacks
      routes <- registry.routes
      http <- EmberServerBuilder.default[IO].withHost(host)
        .withPort(port).withHttpApp(routes.orNotFound).build
    yield http

  def run: IO[Unit] =
    val callbacks = sys.env.get("CALLBACK_URLS").toList
      .flatMap(_.split(",")).map(_.trim).filter(_.nonEmpty).map(URI.create).toSet
    server("jdbc:postgresql://db/postgres", sys.env("POSTGRES_PASSWORD"), callbacks,
      sys.env.get("INCLUDE_DEMO").contains("true"), ipv4"0.0.0.0", port"8081").useForever
