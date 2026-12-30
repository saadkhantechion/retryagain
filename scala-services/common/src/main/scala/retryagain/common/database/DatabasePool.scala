package retryagain.common.database

import cats.effect.IO
import cats.effect.Resource
import com.typesafe.config.Config
import com.zaxxer.hikari.HikariConfig
import com.zaxxer.hikari.HikariDataSource

object DatabasePool:
  def resource(database: Config): Resource[IO, HikariDataSource] =
    Resource.fromAutoCloseable(IO.blocking {
      // SQL diagnostics may expand bind variables containing customer payloads.
      scalikejdbc.GlobalSettings.loggingSQLErrors = false
      scalikejdbc.GlobalSettings.loggingSQLAndTime = scalikejdbc.LoggingSQLAndTimeSettings(enabled = false)
      val config = new HikariConfig()
      config.setJdbcUrl(database.getString("url"))
      config.setUsername(database.getString("user"))
      config.setPassword(database.getString("password"))
      config.setMaximumPoolSize(database.getInt("max-pool-size"))
      new HikariDataSource(config)
    })
