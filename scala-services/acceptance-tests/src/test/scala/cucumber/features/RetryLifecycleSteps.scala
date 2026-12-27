package cucumber.features

import cats.effect.unsafe.implicits.global
import cucumber.state.ScenarioState.current
import cucumber.utils.PostgresUtils
import io.cucumber.scala.EN
import io.cucumber.scala.ScalaDsl
import retryagain.scheduler.SchedulerRegistryDefault
import smithy4s.Document.DString

import java.time.Instant
import java.util.UUID

class RetryLifecycleSteps extends ScalaDsl with EN:
  When("scheduler {string} checks retry limits at {string} with batch size {int}") {
    (id: String, timestamp: String, limit: Int) =>
      val lifecycle = new SchedulerRegistryDefault:
        override lazy val dataSource = PostgresUtils.dataSource
        override lazy val tenant     = current.currentTenant
      current.closedRetries =
        Some(lifecycle.service.closeIneligible(UUID.fromString(id), Instant.parse(timestamp), limit).unsafeRunSync())
  }

  Then("the scheduler closes {int} retry record(s)") { (expected: Int) =>
    assert(current.closedRetries.contains(expected), s"Expected $expected, got ${current.closedRetries}")
  }

  Then("retry deadline is {int} seconds after registration") { (seconds: Int) =>
    val row = PostgresUtils.record("retry_management")
    def instant(column: String): Instant = row(column) match
      case DString(value) => Instant.parse(value)
      case other          => throw new AssertionError(s"Expected timestamp in $column, got $other")
    assert(instant("expires_at") == instant("created_at").plusSeconds(seconds))
  }
