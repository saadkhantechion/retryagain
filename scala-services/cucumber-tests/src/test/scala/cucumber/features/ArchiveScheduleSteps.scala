package cucumber.features

import cats.effect.IO
import cats.effect.unsafe.implicits.global
import com.typesafe.config.ConfigFactory
import cucumber.utils.PostgresUtils
import cucumber.state.ScenarioState.current
import retryagain.management.ManagementRegistryDefault
import com.typesafe.config.ConfigValueFactory.fromAnyRef
import retryagain.smithy.api.archive.ArchiveInvocation
import smithy4s.json.Json
import io.cucumber.scala.{EN, ScalaDsl, Scenario}
import java.net.URI
import java.util.UUID
import scala.concurrent.duration.*
import scala.sys.process.Process
import scala.util.Try
import scalikejdbc.*

class ArchiveScheduleSteps extends ScalaDsl with EN:
  private lazy val settings = ConfigFactory.load().getConfig("retryagain.ftests.aws")
  private val name = s"archive-${UUID.randomUUID()}"
  private val role = "arn:aws:iam::000000000000:role/archive"
  private var function = Option.empty[String]
  private var created = false

  private def aws(args: String*): String =
    val endpoint = settings.getString("scheduler")
    require(URI.create(endpoint).getHost == "127.0.0.1")
    Process(Seq("aws", "--endpoint-url", endpoint, "--region", "us-east-1", "--no-cli-pager") ++ args,
      None, "AWS_ACCESS_KEY_ID" -> "test", "AWS_SECRET_ACCESS_KEY" -> "test").!!.trim

  Given("the archive Lambda is deployed in Floci") {
    val arch = if System.getProperty("os.arch") == "aarch64" then "arm64" else "x86_64"
    function = Some(aws("lambda", "create-function", "--function-name", name, "--runtime", "java21",
      "--architectures", arch, "--handler", "retryagain.archive.ArchiveLambda::handle",
      "--role", role, "--timeout", "45", "--memory-size", "1024",
      "--environment", "Variables={POSTGRES_URL=jdbc:postgresql://db:5432/retryagain_ftests,POSTGRES_PASSWORD=demo,ARCHIVE_BATCH_SIZE=1}",
      "--zip-file", "fileb://" + settings.getString("archive-zip"), "--query", "FunctionArn", "--output", "text"))
    aws("lambda", "wait", "function-active-v2", "--function-name", name)
    ()
  }

  private def schedule(state: String): Unit =
    val action = if created then "update-schedule" else "create-schedule"
    val target = s"""{"Arn":"${function.get}","RoleArn":"$role"}"""
    aws("scheduler", action, "--name", name, "--schedule-expression", "rate(1 minute)",
      "--flexible-time-window", "Mode=OFF", "--target", target, "--state", state)
    created = true
    assert(aws("scheduler", "get-schedule", "--name", name, "--query", "State", "--output", "text") == state)

  private def counts(origin: String = "SCHEDULED") = PostgresUtils.database.readOnly { implicit session =>
    sql"""select (select count(*) from archive_runs),
      (select count(*) from archive_runs where origin=$origin and status='COMPLETED'
         and archived=1 and attempts=1 and publications=1),
      (select count(*) from archived_attempts), (select count(*) from archived_outbox),
      (select count(*) from retry_attempts), (select count(*) from retry_outbox),
      (select count(*) from transactions where status='SUCCESS')"""
      .map(row => (1 to 7).map(row.int(_)).toList).single.apply().get
  }

  private def awaitArchive(origin: String = "SCHEDULED"): Unit =
    val expected = List(1, 1, 1, 1, 0, 0, 1)
    def poll: IO[Unit] = counts(origin).flatMap { actual =>
      if actual == expected then IO.unit else IO.sleep(1.second) *> IO.defer(poll)
    }
    poll.timeout(105.seconds).unsafeRunSync()

  Given("the archive schedule has completed its first run") {
    schedule("ENABLED")
    awaitArchive()
  }
  Given("a disabled archive schedule") { schedule("DISABLED") }
  When("I create an enabled archive schedule") { schedule("ENABLED") }
  When("I disable the archive schedule") { schedule("DISABLED") }
  When("I enable the archive schedule") { schedule("ENABLED") }
  Then("the scheduled Lambda archives the invoice once") { awaitArchive() }
  Then("no new archive run starts for 70 seconds") {
    IO.sleep(70.seconds).unsafeRunSync()
    assert(counts().unsafeRunSync().head == 1)
  }

  private def field(key: String) =
    aws("scheduler", "get-schedule", "--name", name, "--query", key, "--output", "text")

  Given("a managed {word} archive schedule") { (state: String) =>
    val input = Json.writeBlob(ArchiveInvocation("aws.scheduler", Some("<aws.scheduler.scheduled-time>"), Some(21))).toUTF8String
    val target = s"""{"Arn":"${function.get}","RoleArn":"$role","Input":${Json.writeDocumentAsBlob(smithy4s.Document.DString(input)).toUTF8String}}"""
    aws("scheduler", "create-schedule", "--name", name, "--schedule-expression", "rate(2 hours)",
      "--flexible-time-window", "Mode=OFF", "--target", target, "--state", state, "--description", "keep-me")
    created = true
    if state == "ENABLED" then awaitArchive()
  }

  Given("the invoice was archived {int} days ago") { (days: Int) =>
    PostgresUtils.executeInsert(s"""
      UPDATE archive_runs SET status='COMPLETED',finished_at=now();
      UPDATE archive_entries SET archived_at=now()-$days*interval '24 hours';
    """)
  }

  Given("the operator confirmed the current purge preview") {
    val repository = new retryagain.common.purge.PurgeRepositoryDefault:
      override lazy val database = PostgresUtils.database
      override lazy val eventBridge = true
    val preview = repository.preview("test-user").unsafeRunSync()
    assert(preview.eligible == 1)
    current.management.request.payload = s"""{"token":"${preview.token}","confirmation":"PURGE"}"""
  }

  Then("only archived delivery history is purged") {
    def check: IO[Unit] = PostgresUtils.database.readOnly { implicit session =>
      sql"""select count(*) from archive_entries e join archive_runs j on j.id=e.purge_run_id
        join retry_management r using(retry_management_id)
        join transactions t on (t.service,t.grp,t.id)=(r.service,r.grp,r.id)
        where t.status='SUCCESS' and r.state='RESOLVED' and e.purged_at is not null
          and j.operation='PURGE' and j.status='COMPLETED' and j.archived=1 and j.attempts=1 and j.publications=1
          and not exists(select 1 from archived_outbox) and not exists(select 1 from archived_attempts)"""
        .map(_.int(1)).single.apply().contains(1)
    }.flatMap(ok => if ok then IO.unit else IO.sleep(1.second) *> IO.defer(check))
    check.timeout(35.seconds).unsafeRunSync()
  }

  When("EventBridge dispatches the due purge") {
    val input = Json.writeBlob(ArchiveInvocation("purge.scheduler", Some("<aws.scheduler.scheduled-time>"), Some(180))).toUTF8String
    val target = s"""{"Arn":"${function.get}","RoleArn":"$role","Input":${Json.writeDocumentAsBlob(smithy4s.Document.DString(input)).toUTF8String}}"""
    aws("scheduler", "create-schedule", "--name", name, "--schedule-expression", "rate(7 days)",
      "--flexible-time-window", "Mode=OFF", "--target", target)
    created = true
  }

  Then("the weekly purge targets the same Lambda") {
    val schedule = name + "-purge"
    def value(key: String) = aws("scheduler", "get-schedule", "--name", schedule, "--query", key, "--output", "text")
    assert(value("State") == "ENABLED" && value("ScheduleExpression") == "rate(7 days)")
    assert(value("Target.Arn") == function.get && value("Target.Input").contains("purge.scheduler"))
    aws("scheduler", "delete-schedule", "--name", schedule)
    ()
  }

  private var missing = false
  Given("the archive Lambda target is missing") { missing = true }

  When("I send the archive management request to Floci") {
    val registry = new ManagementRegistryDefault:
      override lazy val access = retryagain.common.access.TestAccess.console(current.cognito)
      override lazy val dataSource = PostgresUtils.dataSource
      override lazy val archiveSettings = ConfigFactory.empty()
        .withValue("eventbridge", fromAnyRef(true))
        .withValue("region", fromAnyRef("us-east-1"))
        .withValue("endpoint", fromAnyRef(settings.getString("scheduler")))
        .withValue("schedule", fromAnyRef(name))
        .withValue("group", fromAnyRef("default"))
        .withValue("function", fromAnyRef(if missing then function.get + "-missing" else function.get))
        .withValue("role", fromAnyRef(role))
    val exchange = current.management
    registry.routes.use(routes => exchange.invoke(routes.orNotFound)).unsafeRunSync()
    if exchange.response.status == 200 && exchange.request.url == "/management/archives/schedule" && exchange.request.method == "PUT" then created = true
    if exchange.response.status == 204 then created = false
  }

  Then("Floci retains the archive target and description with state {word} and interval {int}") {
    (state: String, hours: Int) =>
      assert(field("State") == state)
      assert(field("ScheduleExpression") == s"rate($hours hours)")
      assert(field("Target.Arn") == function.get && field("Target.RoleArn") == role)
      assert(field("Description") == "keep-me")
  }

  Then("the manual Lambda invocation completes the accepted archive run") {
    awaitArchive("MANUAL")
    val id = com.jayway.jsonpath.JsonPath.parse(current.management.response.body).read[String]("$.id")
    val matched = PostgresUtils.database.readOnly { implicit session =>
      sql"""select count(*) from archive_runs where id=cast($id as uuid)
            and cutoff=requested_at - interval '12 days'""".map(_.int(1)).single.apply().get
    }.unsafeRunSync()
    assert(matched == 1)
  }

  After { (_: Scenario) =>
    val deleted = Try(if created then aws("scheduler", "delete-schedule", "--name", name))
    function.foreach(_ => aws("lambda", "delete-function", "--function-name", name))
    deleted.get
    ()
  }
