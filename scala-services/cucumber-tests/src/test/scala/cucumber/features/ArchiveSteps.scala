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
