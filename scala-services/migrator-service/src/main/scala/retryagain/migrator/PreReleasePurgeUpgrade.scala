package retryagain.migrator

import javax.sql.DataSource
import org.flywaydb.core.Flyway
import scalikejdbc.*
import scala.util.Using
import scala.io.Source
import java.nio.charset.StandardCharsets.UTF_8
import java.util.zip.CRC32

/** Only the known pre-release V001 may receive the append-only purge extension.
  * Remove this bridge when V001 freezes. Unknown histories still fail normal Flyway validation.
  */
private[migrator] object PreReleasePurgeUpgrade:
  private val previous = -817083630
  private val extended = -33111396
  private val marker = "-- Level 1 purge extension"

  private def checksum(sql: String): Int =
    val crc = new CRC32()
    sql.linesIterator.foreach(line => crc.update(line.getBytes(UTF_8)))
    crc.getValue.toInt

  def apply(source: DataSource, flyway: Flyway): Unit =
    val changed = DB(source.getConnection).localTx { implicit session =>
      val installed = sql"select to_regclass('retryagain.flyway_schema_history') is not null"
        .map(_.boolean(1)).single.apply().contains(true)
      if !installed then false
      else
        sql"set local search_path to retryagain, pg_temp".execute.apply()
        sql"lock table flyway_schema_history in share row exclusive mode".execute.apply()
        val versions = sql"""select script, checksum, success from flyway_schema_history where type <> 'SCHEMA'"""
          .map(r => (r.string("script"), r.intOpt("checksum"), r.boolean("success"))).list.apply()
        val script = "V001__registration.sql"
        if versions != List((script,Some(previous),true)) then false
        else
          val full = Using.resource(Source.fromResource("db/migration/" + script))(_.mkString)
          val split = full.indexOf(marker)
          require(split > 0 && checksum(full.take(split)) == previous && checksum(full) == extended)
          sql"set local lock_timeout = '5s'".execute.apply()
          val applied = sql"select to_regclass('retryagain.purge_policy') is not null"
            .map(_.boolean(1)).single.apply().get
          if !applied then SQL(full.substring(split)).execute.apply()
          // DDL above is atomic. An interrupted run can finish Flyway reconciliation on retry.
          sql"""select r.operation,r.retention_days,e.purged_at,e.purge_run_id,p.revision
                from archive_runs r,archive_entries e,purge_policy p limit 0""".execute.apply()
          require(sql"select count(*) from purge_policy".map(_.int(1)).single.apply().contains(1))
          true
    }
    if changed then
      flyway.repair()
      ()
