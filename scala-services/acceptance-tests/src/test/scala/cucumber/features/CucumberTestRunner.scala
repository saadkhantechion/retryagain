package cucumber.features

import io.cucumber.junit.{Cucumber, CucumberOptions}
import org.junit.runner.RunWith

@RunWith(classOf[Cucumber])
@CucumberOptions(
  features = Array("classpath:management/Callback.feature"),
  glue = Array("acceptance"),
  plugin = Array("pretty", "html:target/cucumber.html")
)
class CucumberTestRunner

object CucumberTestRunner:
  @org.junit.BeforeClass
  def migrateDatabase(): Unit = acceptance.Postgres.migrate()
