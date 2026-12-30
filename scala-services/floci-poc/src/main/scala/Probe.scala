package retryagain.poc

import com.typesafe.config.ConfigFactory
import scalikejdbc.*

final class Probe:
  def handle(event: java.util.Map[String, String]): String =
    val url = ConfigFactory.load().getString("probe.url")
    val connection = java.sql.DriverManager.getConnection(url, "postgres", "demo")
    DB(connection).localTx { implicit session =>
      sql"""insert into invocations (source) values (${event.get("source")})""".update.apply()
    }
    "recorded"
