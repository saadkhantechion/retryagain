package retryagain.migrator

import org.flywaydb.core.Flyway
import javax.sql.DataSource

trait FlywayMigrator extends DatabaseMigrator:
  lazy val source: DataSource
  def migrate(): Unit =
    val flyway = Flyway
      .configure()
      .dataSource(source)
      .defaultSchema("retryagain")
      .schemas("retryagain")
      .locations("classpath:db/migration")
      .cleanDisabled(true)
      .load()
    PreReleasePurgeUpgrade(source, flyway)
    flyway.migrate()
    ()
