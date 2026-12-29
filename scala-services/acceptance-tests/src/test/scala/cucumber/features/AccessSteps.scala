package cucumber.features

import cucumber.state.ScenarioState.current
import io.cucumber.scala.EN
import io.cucumber.scala.ScalaDsl
import retryagain.common.access.TestAccess

class AccessSteps extends ScalaDsl with EN:
  Given("the API caller uses {string} credentials") { (identity: String) =>
    current.cognito = identity.startsWith("pool ")
    val header = identity match
      case "missing" | "pool missing" => None
      case "malformed"                => Some("Bearer invalid")
      case other                      => Some(TestAccess.header(other))
    List(current.management, current.receiver).foreach { exchange =>
      exchange.request.headers = (exchange.request.headers - "Authorization") ++ header.map("Authorization" -> _)
    }
  }

  When("retention processes resolved transactions through {string}") { (cutoff: String) =>
    import cats.effect.unsafe.implicits.global
    val repository = new retryagain.common.archive.RetentionRepositoryDefault:
      override lazy val database = cucumber.utils.PostgresUtils.database
    current.redacted = Some(repository.redactResolved(java.time.Instant.parse(cutoff), 1).unsafeRunSync())
  }

  Then("retention redacted {int} transaction(s)") { (count: Int) =>
    assert(current.redacted.contains(count))
  }
