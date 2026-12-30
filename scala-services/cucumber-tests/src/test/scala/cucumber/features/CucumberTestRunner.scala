package cucumber.features

import cucumber.utils.PostgresUtils
import io.cucumber.junit.Cucumber
import io.cucumber.junit.CucumberOptions
import org.junit.runner.RunWith

@RunWith(classOf[Cucumber])
@CucumberOptions(
  features = Array(
    "classpath:cucumber/features/Callback.feature",
    "classpath:cucumber/features/Policy.feature",
    "classpath:cucumber/features/Receiver.feature",
    "classpath:cucumber/features/Scheduler.feature",
    "classpath:cucumber/features/RetryLifecycle.feature"
  ),
  plugin = Array("pretty", "html:target/cucumber.html")
)
class CucumberTestRunner

object CucumberTestRunner:
  @org.junit.BeforeClass
  def beforeAll(): Unit =
    PostgresUtils.resetSchema()
    PostgresUtils.migrate()
