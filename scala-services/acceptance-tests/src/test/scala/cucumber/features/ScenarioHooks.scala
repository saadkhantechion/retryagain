package cucumber.features

import cucumber.state.ScenarioState
import cucumber.utils.PostgresUtils
import io.cucumber.scala.ScalaDsl
import io.cucumber.scala.Scenario

class ScenarioHooks extends ScalaDsl:
  Before { (scenario: Scenario) =>
    println(s"Before Scenario : ${scenario.getName}")
    ScenarioState.clear()
    ScenarioState.current.platformScenario = scenario.getSourceTagNames.contains("@platform")
    PostgresUtils.truncateTables(scenario.getSourceTagNames.contains("@isolation"))
  }
