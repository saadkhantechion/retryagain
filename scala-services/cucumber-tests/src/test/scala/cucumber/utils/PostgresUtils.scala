package cucumber.utils

import com.typesafe.config.ConfigFactory
import cats.effect.unsafe.implicits.global
import org.postgresql.ds.PGSimpleDataSource
import scalikejdbc.*
import smithy4s.Document
import smithy4s.Document.*
import smithy4s.json.Json

object PostgresUtils:
  lazy val dataSource: javax.sql.DataSource =
    val database = ConfigFactory.load().getConfig("retryagain.ftests.database")
    val ds       = new PGSimpleDataSource()
    ds.setURL(database.getString("url"))
    ds.setUser(database.getString("user"))
    ds.setPassword(database.getString("password"))
    ds

  lazy val database = new retryagain.common.database.RequestDatabase(dataSource)
  lazy val migrator = new retryagain.migrator.FlywayMigrator:
    override lazy val source = PostgresUtils.dataSource

  private def transaction[A](operation: DBSession => A): A =
    database.localTx(operation).unsafeRunSync()

  private def requireTestDatabase()(implicit session: DBSession): Unit =
    val database = sql"select current_database()".map(_.string(1)).single.apply().get
    require(database == "retryagain_ftests", s"Refusing to reset database $database")

  def resetSchema(): Unit =
    DB(dataSource.getConnection).localTx { implicit session =>
      requireTestDatabase()
      sql"drop schema if exists retryagain cascade".execute.apply()
      ()
    }

  def migrate(): Unit = migrator.migrate()

  /** Let PostgreSQL JDBC handle statement boundaries, including semicolons inside quoted values. */
  private def insert(statements: String)(using DBSession): Unit =
    requireTestDatabase()
    require(!statements.isBlank, "Expected SQL fixture statements")
    SQL(statements).execute.apply()
    ()

  def executeInsert(statements: String): Unit =
    transaction(implicit session => insert(statements))

  def truncateTables(): Unit =
    transaction { implicit session =>
      requireTestDatabase()
      sql"truncate table purge_policy".execute.apply()
      sql"insert into purge_policy default values".update.apply()
      sql"""truncate table alert_events, alert_rules, archived_attempts, archived_outbox, archive_entries, archive_schedule, archive_runs,
              recovery_audit, bulk_controls, bulk_outbox, bulk_retry_items, dead_letters, bulk_retry, retry_attempts, retry_outbox, retry_management, transactions,
              configuration_history, app_users, policies, schedulers, callbacks restart identity""".execute.apply()
      ()
    }

  private def table(name: String): SQLSyntax =
    val identifier = name.toLowerCase(java.util.Locale.ROOT) match
      case "transaction" => "transactions"
      case "callback"    => "callbacks"
      case "scheduler"   => "schedulers"
      case "policy"      => "policies"
      case other         => other
    require(identifier.matches("[a-z_][a-z0-9_]*"), "Invalid table name")
    SQLSyntax.createUnsafely("\"" + identifier + "\"")

  def policyScheduler(service: String, group: String): Option[String] =
    transaction { implicit session =>
      sql"select scheduler_id from policies where service=$service and grp=$group"
        .map(_.stringOpt(1))
        .single
        .apply()
        .getOrElse(throw new AssertionError(s"Missing policy $service / $group"))
    }

  def count(name: String): Long =
    transaction { implicit session =>
      sql"select count(*) from ${table(name)}".map(_.long(1)).single.apply().get
    }

  /** Require exactly one row so assertions cannot accidentally use an arbitrary record. */
  def record(name: String): Map[String, Document] =
    transaction(session => singleRecord(name)(using session))

  private def singleRecord(name: String)(using DBSession): Map[String, Document] =
    sql"set local time zone 'UTC'".execute.apply()
    val rows = sql"select row_to_json(r)::text from ${table(name)} r limit 2".map(_.string(1)).list.apply()
    require(rows.size == 1, s"Expected one row in $name, found ${rows.size} (limit 2)")
    Json.readDocument(rows.head) match
      case Right(DObject(fields)) => fields
      case _                      => throw new AssertionError(s"Cannot decode $name row")

  def field(row: Map[String, Document], path: String): Option[Document] =
    path.split("[.]", -1).foldLeft(Option[Document](DObject(row))) { (current, key) =>
      current.flatMap {
        case DObject(fields) => fields.get(key)
        case _               => None
      }
    }

  def seedLoad(rows: Int): Unit = transaction { implicit session =>
    requireTestDatabase()
    sql"""insert into transactions(service,grp,id,original,payload_is_json,original_context,occurred_at,status)
      select service,grp,gen_random_uuid(),'sample',false,'{"contractVersion":"1.0"}','2026-01-01T00:00:00Z','FAILED'
      from policies cross join generate_series(1,$rows)""".update.apply()
    sql"""insert into retry_management(service,grp,id,policy_id,policy_version,retry_limit,state,due,interval_snapshot,callback_snapshot)
      select t.service,t.grp,t.id,p.policy_id,p.version,p.retry_count,'PENDING',t.occurred_at,p.retry_interval,c.endpoint
      from transactions t join policies p using(service,grp) join callbacks c on p.callback_id=c.id""".update.apply()
    ()
  }

  def verifyBatches(rows: Int, batches: Int): Unit = transaction { implicit session =>
    val valid = sql"""select count(*) from bulk_retry where processed=$rows and accepted=$rows and revision=$batches"""
      .map(_.int(1))
      .single
      .apply()
      .get
    assert(valid == 1, s"Expected $rows accepted across $batches generations")
  }

  def verifyLoad(rows: Int, state: String, revision: Int): Unit = transaction { implicit session =>
    val matched = sql"""select count(*) from retry_management r where state=$state and revision=$revision and attempts=0
      and (state<>'QUEUED' or exists(select 1 from retry_outbox o where o.retry_management_id=r.retry_management_id and o.revision=r.revision))
      and (state<>'PENDING' or revision=0 or exists(select 1 from recovery_audit a where (a.service,a.grp,a.id,a.revision)=(r.service,r.grp,r.id,r.revision) and action='REPLAY'))"""
      .map(_.int(1))
      .single
      .apply()
      .get
    assert(matched == rows, s"Expected $rows $state rows at revision $revision, got $matched")
  }

  def expiryExtended: Boolean =
    transaction { implicit session =>
      sql"""select expires_at = updated_at + interval '24 hours' and expires_at > now()
            from retry_management""".map(_.boolean(1)).single.apply().get
    }

  def completionDelay: Int =
    transaction { implicit session =>
      sql"""select extract(epoch from r.due-a.completed_at)::int
        from retry_management r join retry_attempts a using(retry_management_id)
        where a.started_at<=a.completed_at and r.last_attempt_at=a.completed_at""".map(_.int(1)).single.apply().get
    }

  def receiverState(service: String, group: String, id: String): Option[(String, String, String, Long, Boolean)] =
    transaction { implicit session =>
      sql"""select t.status,t.original,r.state,r.revision,
          (r.due is not null) as scheduled from transactions t
          join retry_management r using(service,grp,id)
          join policies p on p.policy_id=r.policy_id and p.service=r.service and p.grp=r.grp
          where t.service=$service and t.grp=$group and t.id=cast($id as uuid)"""
        .map(row =>
          (
            row.string("status"),
            row.string("original"),
            row.string("state"),
            row.long("revision"),
            row.boolean("scheduled")
          )
        )
        .single
        .apply()
    }

  def calendarDue(candidate: java.time.Instant): java.time.Instant =
    transaction { implicit session =>
      sql"""select retry_open_at($candidate,'{"timeZone":"America/New_York","weekdays":[1,2,3,4,5],
        "opensAt":"09:00","closesAt":"17:00","holidays":["2026-01-01"]}'::jsonb)"""
        .map(_.timestamp(1).toInstant)
        .single
        .apply()
        .get
    }
