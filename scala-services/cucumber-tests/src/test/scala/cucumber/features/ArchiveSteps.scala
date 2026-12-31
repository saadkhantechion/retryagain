package cucumber.features

import cats.effect.IO
import cats.effect.unsafe.implicits.global
import cucumber.utils.PostgresUtils
import io.cucumber.scala.{EN, ScalaDsl}
import retryagain.archive.ArchiveBatchRepositoryDefault
import scalikejdbc.*

class ArchiveSteps extends ScalaDsl with EN:
  Given("a resolved invoice with a published execution and a completed callback") {
    PostgresUtils.executeInsert("""
      INSERT INTO callbacks(id,name,endpoint)
      VALUES ('d5954046-3fbc-4b1b-8e8b-3599dd505632','Billing','{"http":{"url":"https://example.org"}}');
      INSERT INTO policies(service,grp,version,delay_seconds,callback_id,retry_count,retry_interval)
      VALUES ('BillingService','Invoices',1,30,'d5954046-3fbc-4b1b-8e8b-3599dd505632',3,'{"fixed":{"intervalSeconds":30}}');
      INSERT INTO transactions(service,grp,id,original,payload_is_json,original_context,occurred_at,status)
      VALUES ('BillingService','Invoices','459d4063-fbae-41d5-96cf-9b70aa90f311','opaque',false,
        '{"contractVersion":"1.0"}','2020-01-01T00:00:00Z','SUCCESS');
      INSERT INTO retry_management(service,grp,id,policy_id,policy_version,retry_limit,state,revision,updated_at)
      SELECT service,grp,'459d4063-fbae-41d5-96cf-9b70aa90f311',policy_id,version,3,'RESOLVED',4,
        now()-interval '40 days' FROM policies;
      INSERT INTO retry_outbox(retry_management_id,revision,created_at,published_at)
      SELECT retry_management_id,3,updated_at,updated_at FROM retry_management;
      INSERT INTO retry_attempts(execution_id,retry_management_id,attempt_number,callback_type,started_at,completed_at,outcome,http_status)
      SELECT execution_id,retry_management_id,1,'http',created_at,published_at,'DELIVERED',200 FROM retry_outbox;
      """)
  }

  Given("an archive is queued with a cutoff of {int} days ago") { (days: Int) =>
    PostgresUtils.executeInsert(s"""insert into archive_runs(origin,actor,cutoff)
       values ('MANUAL','test',now()-$days * interval '24 hours')""")
  }

  Given("a committed archive batch before interruption") {
    PostgresUtils.executeInsert("""
      UPDATE archive_runs SET status='RUNNING', archived=1, attempts=1, publications=1;
      INSERT INTO archive_entries(retry_management_id,run_id)
        SELECT r.retry_management_id,j.id FROM retry_management r CROSS JOIN archive_runs j;
      INSERT INTO archived_outbox SELECT * FROM retry_outbox;
      INSERT INTO archived_attempts SELECT * FROM retry_attempts;
      DELETE FROM retry_attempts;
      DELETE FROM retry_outbox;
      """)
  }

  private def process(limit: Int): IO[Unit] =
    val repository = new ArchiveBatchRepositoryDefault:
      override lazy val database = PostgresUtils.database
    repository.tick(limit)

  When("the archive worker processes a batch of {int}") { (limit: Int) =>
    process(limit).unsafeRunSync()
  }

  When("two archive workers process the same job") {
    IO.both(process(10), process(10)).unsafeRunSync()
    ()
  }

  Then("the archive schedule advances one interval from the scheduled run") {
    val advanced = PostgresUtils.database.readOnly { implicit session =>
      sql"""select s.next_run = j.requested_at + s.every_hours * interval '1 hour'
            from archive_schedule s cross join archive_runs j""".map(_.boolean(1)).single.apply()
    }.unsafeRunSync()
    assert(advanced.contains(true), "Expected the next occurrence one interval after the accepted run")
  }

  Then("the original archive cutoff is preserved") {
    val unchanged = PostgresUtils.database.readOnly { implicit session =>
      sql"""select cutoff = requested_at - interval '30 days' from archive_runs""".map(_.boolean(1)).single.apply()
    }.unsafeRunSync()
    assert(unchanged.contains(true), "Resuming must retain the queued cutoff")
  }

  Then("the failed and completed archive runs each own one entry") {
    val runs = PostgresUtils.database.readOnly { implicit session =>
      sql"""select j.status, j.archived, count(e.run_id)
            from archive_runs j left join archive_entries e on j.id=e.run_id
            group by j.id""".map(r => (r.string(1), r.long(2), r.long(3))).list.apply()
    }.unsafeRunSync()
    assert(runs.toSet == Set(("FAILED", 1L, 1L), ("COMPLETED", 1L, 1L)), s"Unexpected archive ownership: $runs")
  }

  Then("the failed purge left its archive marker unchanged") {
    val failed = PostgresUtils.database.localTx { implicit session =>
      sql"drop trigger reject_purge on archived_outbox".execute.apply()
      sql"drop function reject_purge_test()".execute.apply()
      sql"""select j.status='FAILED' and e.purged_at is null and e.purge_run_id is null
            from archive_runs j cross join archive_entries e where j.operation='PURGE'""".map(_.boolean(1)).single.apply()
    }.unsafeRunSync()
    assert(failed.contains(true))
  }

  Then("the resumed purge leaves its counters unchanged") {
    val resumed = PostgresUtils.database.readOnly { implicit session =>
      sql"""select status='COMPLETED' and archived=1 and cutoff=requested_at-interval '180 days'
           from archive_runs where operation='PURGE'""".map(_.boolean(1)).single.apply()
    }.unsafeRunSync()
    assert(resumed.contains(true))
  }

  Then("a zero-attempt archive has a completed purge marker") {
    val marked = PostgresUtils.database.readOnly { implicit session =>
      sql"""select e.purged_at is not null and p.status='COMPLETED' and p.attempts=0 and p.publications=0
            from archive_entries e join archive_runs p on p.id=e.purge_run_id""".map(_.boolean(1)).single.apply()
    }.unsafeRunSync()
    assert(marked.contains(true))
  }

  Given("the operator cleared the confirmation text") {
    val req = cucumber.state.ScenarioState.current.management.request
    req.payload = req.payload.replace("\"PURGE\"", "\"\"")
  }

  Given("the weekly purge is enabled for EventBridge") {
    PostgresUtils.executeInsert("UPDATE purge_policy SET enabled=true,next_run=null;")
  }

  private val occurrence = java.util.UUID.fromString("6a897bc5-156d-4406-b4aa-5a04239f739e")

  private def scheduledPurge: IO[Unit] =
    val repository = new ArchiveBatchRepositoryDefault:
      override lazy val database = PostgresUtils.database
    repository.purge(occurrence, 180, 10, 2)

  When("two workers receive the same purge occurrence concurrently") {
    IO.both(scheduledPurge, scheduledPurge).void.unsafeRunSync()
  }

  When("the scheduled purge occurrence arrives") {
    scheduledPurge.unsafeRunSync()
  }

  Then("exactly one scheduled purge was recorded") {
    val runs = PostgresUtils.database.readOnly { implicit session =>
      sql"""select id,origin,status from archive_runs where operation='PURGE'"""
        .map(r => (r.string(1),r.string(2),r.string(3))).list.apply()
    }.unsafeRunSync()
    assert(runs == List((occurrence.toString, "SCHEDULED", "COMPLETED")))
  }

  Then("the original archive is still the only active job") {
    val runs = PostgresUtils.database.readOnly { implicit session =>
      sql"select operation,status from archive_runs".map(r => (r.string(1),r.string(2))).list.apply()
    }.unsafeRunSync()
    assert(runs == List(("ARCHIVE", "RUNNING")))
  }

  Then("the subsequent archive completed without moving any history") {
    val empty = PostgresUtils.database.readOnly { implicit session =>
      sql"""select count(*) from archive_runs where operation='ARCHIVE' and status='COMPLETED'
            and archived=0 and attempts=0 and publications=0""".map(_.int(1)).single.apply()
    }.unsafeRunSync()
    assert(empty.contains(1))
  }
