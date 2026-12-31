package retryagain.migrator

import cats.effect.IO
import cats.effect.IOApp
import com.typesafe.config.ConfigFactory
import org.postgresql.ds.PGSimpleDataSource

object MigratorMain extends IOApp.Simple:
  def run: IO[Unit] = IO.blocking {
    val database   = ConfigFactory.load().getConfig("retryagain.migrator.database")
    val dataSource = new PGSimpleDataSource()
    dataSource.setURL(database.getString("url"))
    dataSource.setUser(database.getString("user"))
    dataSource.setPassword(database.getString("password"))

    if database.getBoolean("setup") then DatabaseSetup.initialize(dataSource, database)
    else
      val migrator = new FlywayMigrator:
        override lazy val source = dataSource
      migrator.migrate()
      if database.getBoolean("grants") then DatabaseSetup.grant(dataSource)
  }
