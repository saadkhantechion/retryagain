package cucumber.features

import cucumber.utils.PostgresUtils
import io.cucumber.junit.{Cucumber, CucumberOptions}
import org.junit.runner.RunWith

@RunWith(classOf[Cucumber])
@CucumberOptions(
  plugin = Array("pretty", "html:target/cucumber.html")
)
class CucumberTestRunner

object CucumberTestRunner:
  @org.junit.BeforeClass
  def migrateDatabase(): Unit = PostgresUtils.migrate()
