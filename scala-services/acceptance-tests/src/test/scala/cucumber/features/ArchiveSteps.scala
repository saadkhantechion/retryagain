package cucumber.features

import cats.effect.IO
import cats.effect.unsafe.implicits.global
import cucumber.state.ScenarioState.current
import cucumber.utils.PostgresUtils
import io.cucumber.scala.{EN, ScalaDsl}
import retryagain.common.archive.ArchiveBatchRepositoryDefault

class ArchiveSteps extends ScalaDsl with EN:
  private val batches = new ArchiveBatchRepositoryDefault:
    override lazy val database = PostgresUtils.database

  Given("an archive is queued with a cutoff of {int} days ago") { (days: Int) =>
    PostgresUtils.executeInsert(s"""insert into archive_runs(origin,actor,cutoff)
       values ('MANUAL','test',now()-$days * interval '24 hours')""")
  }

  Given("a committed archive batch before interruption") {
    batches.tick(1).unsafeRunSync()
  }

  When("the archive worker processes a batch of {int}") { (limit: Int) =>
    batches.tick(limit).unsafeRunSync()
  }

  When("two archive workers process the same job") {
    val batch = batches.tick(10)
    IO.both(batch, batch).unsafeRunSync()
    ()
  }
