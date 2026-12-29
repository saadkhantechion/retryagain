package cucumber.features

import cats.effect.IO
import cats.effect.unsafe.implicits.global
import cucumber.state.ScenarioState.current
import cucumber.utils.PostgresUtils
import io.cucumber.scala.EN
import io.cucumber.scala.ScalaDsl
import retryagain.common.policy.RetryTiming
import retryagain.scheduler.SchedulerRegistryDefault
import retryagain.smithy.api.policy.RetryInterval
import smithy4s.Blob
import smithy4s.json.Json

import java.time.Instant

class SchedulingSteps extends ScalaDsl with EN:
  Given("a load sample of due transactions")(() => PostgresUtils.seedLoad(LoadProbe.rows))
  When("scheduler workers drain the load sample") { () =>
    val batch = LoadProbe.schedulerBatch
    val results = LoadProbe.pooled { source =>
      val registry = new SchedulerRegistryDefault:
        override lazy val dataSource = source
      LoadProbe.measure("scheduler", LoadProbe.batches(batch) + LoadProbe.workers, LoadProbe.workers) { _ =>
        registry.scheduler.poll(Instant.parse("2026-01-02T00:00:00Z"), batch).map(n => (n, n))
      }
    }
    assert(results.forall(n => n >= 0 && n <= batch))
    current.claimed = Some(results.sum)
  }
  Then("each load identity has one queued execution") { () =>
    assert(current.claimed.contains(LoadProbe.rows))
    PostgresUtils.verifyLoad(LoadProbe.rows, "QUEUED", 1)
    assert(PostgresUtils.count("retry_outbox") == LoadProbe.rows)
  }

  When("the next retry after {int} completed attempts at {string} uses") {
    (completed: Int, timestamp: String, json: String) =>
      val interval = Json.read[RetryInterval](Blob(json)).fold(error => throw error, identity)
      current.nextDue = Some(RetryTiming.nextDue(interval, completed, Instant.parse(timestamp)))
  }
  Then("the next due time is {string}") { (time: String) =>
    assert(current.nextDue.contains(Instant.parse(time)), s"Unexpected due time ${current.nextDue}")
  }
  When("{int} scheduler worker(s) poll at {string} with batch size {int}") {
    (workers: Int, timestamp: String, limit: Int) =>
      val polls = List.fill(workers) {
        val registry = new SchedulerRegistryDefault:
          override lazy val dataSource = PostgresUtils.dataSource
        registry.scheduler.poll(Instant.parse(timestamp), limit)
      }
      current.claimed = Some(IO.parSequenceN(workers)(polls).unsafeRunSync().sum)
  }
  Then("the workers queue {int} retry/retries") { (count: Int) =>
    assert(current.claimed.contains(count), s"Unexpected claim count ${current.claimed}")
  }
