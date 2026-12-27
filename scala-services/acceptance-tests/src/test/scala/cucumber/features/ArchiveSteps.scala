package cucumber.features

import cats.effect.IO
import cats.effect.unsafe.implicits.global
import cucumber.state.ScenarioState.current
import cucumber.utils.PostgresUtils
import io.cucumber.scala.{EN, ScalaDsl}
import retryagain.common.{ArchiveBatchRepositoryDefault, ArchiveWorker, WorkerTenants}

class ArchiveSteps extends ScalaDsl with EN:
  private val batches = new ArchiveBatchRepositoryDefault:
    override lazy val database = PostgresUtils.database

  Given("an archive is queued with a cutoff of {int} days ago") { (days: Int) =>
    PostgresUtils.executeInsert(s"""insert into archive_runs(origin,actor,cutoff)
       values ('MANUAL','test',now()-$days * interval '24 hours')""")
  }

  Given("a committed archive batch before interruption") {
    batches.tick(current.currentTenant, 1).unsafeRunSync()
  }

  When("the archive worker processes a batch of {int}") { (limit: Int) =>
    batches.tick(current.currentTenant, limit).unsafeRunSync()
  }

  When("two archive workers process the same tenant") {
    val batch = batches.tick(current.currentTenant, 10)
    IO.both(batch, batch).unsafeRunSync()
    ()
  }

  When("the shared archive worker polls active tenants") {
    new ArchiveWorker(new WorkerTenants(PostgresUtils.dataSource, None), batches).poll(10).unsafeRunSync()
  }
