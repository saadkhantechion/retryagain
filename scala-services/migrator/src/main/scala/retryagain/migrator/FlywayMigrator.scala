package retryagain.migrator

import javax.sql.DataSource
import org.flywaydb.core.Flyway

trait FlywayMigrator extends DatabaseMigrator:
  lazy val source: DataSource
  lazy val includeDemo: Boolean = false
  def migrate(): Unit =
    Flyway.configure()
      .dataSource(source)
      .locations("classpath:db/migration")
      .placeholders(java.util.Map.of("includeDemo", includeDemo.toString))
      .cleanDisabled(true)
      .load()
      .migrate()
    ()
