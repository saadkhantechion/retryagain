package cucumber.features

import cats.effect.IO
import cats.effect.unsafe.implicits.global
import cucumber.state.ScenarioState.current
import cucumber.utils.PostgresUtils
import io.cucumber.scala.{EN, ScalaDsl}
import retryagain.common.*
import retryagain.executor.{CallbackClient, TenantExecutor}
import retryagain.messaging.{ExecutionJson, ExecutionPublisher}
import retryagain.scheduler.TenantScheduler
import retryagain.smithy.api.receiver.ExecutionRequest
import retryagain.smithy.api.tenant.TenantStatus
import java.time.Instant
import java.util.UUID
import java.nio.charset.StandardCharsets.UTF_8

class TenantDeliverySteps extends ScalaDsl with EN:
  private val labels = List("acme", "globex")
  private def workers(mode: String): WorkerTenants =
    new WorkerTenants(PostgresUtils.dataSource, if mode == "shared" then None else Some(PostgresUtils.tenants(mode)))

  Given("both tenants have the following SQL fixtures") { (sql: String) =>
    labels.foreach { label =>
      PostgresUtils.insertFor(PostgresUtils.tenants(label), sql.replace("TENANT_LABEL", label))
    }
  }

  Given("both tenants have the same queued execution") {
    labels.foreach { label =>
      PostgresUtils.insertFor(
        PostgresUtils.tenants(label),
        """
        update retry_management set state='QUEUED',due=null,revision=3;
        insert into retry_outbox(execution_id,retry_management_id,revision,created_at)
        select 'cd822836-7745-4ce2-b005-667f5b2721ee',retry_management_id,revision,now() from retry_management;
      """
      )
    }
  }

  When("{int} {word} scheduler replica(s) poll the tenant registry") { (count: Int, mode: String) =>
    val jobs = List.fill(count)(new TenantScheduler(workers(mode)).poll(Instant.parse("2026-01-01T10:00:00Z"), 10))
    current.claimed = Some(IO.parSequenceN(count)(jobs).unsafeRunSync().sum)
  }

  When("the {word} relay sweeps the tenant outboxes")((mode: String) => publish(mode))

  private def publish(mode: String): Unit =
    val result = for
      messages <- IO.ref(List.empty[ExecutionRequest])
      publisher = new ExecutionPublisher:
        def publish(request: ExecutionRequest): IO[Unit] =
          val key     = ExecutionJson.key(request).getBytes(UTF_8)
          val decoded = ExecutionJson.verified(key, ExecutionJson.encode(request).toArray).get
          messages.update(decoded :: _)
      count <- new TenantScheduler(workers(mode)).publish(publisher)
      sent  <- messages.get
    yield (count, sent)
    val (count, sent) = result.unsafeRunSync()
    current.acknowledgements = count
    current.deliveries = sent

  Then("the published references belong to {string}") { (names: String) =>
    val expected = names.split(",").toList.map(label => PostgresUtils.tenants(label).tenantId)
    assert(current.acknowledgements == expected.size)
    assert(current.deliveries.map(_.tenantId).sorted == expected.sorted)
    assert(current.deliveries.map(ExecutionJson.key).distinct.size == expected.size)
  }

  private def request(label: String): ExecutionRequest =
    current.executionRequest.copy(
      tenantId = PostgresUtils.tenants.get(label).map(_.tenantId).getOrElse(UUID.randomUUID()),
      executionUUID = UUID.fromString("cd822836-7745-4ce2-b005-667f5b2721ee"),
      transactionUUID = UUID.fromString("459d4063-fbae-41d5-96cf-9b70aa90f311"),
      transactionGroupName = retryagain.smithy.api.receiver.ScopeName("Invoices"),
      retryPolicyUUID = UUID.fromString("55afeca8-2d67-4174-939a-05bafee61cf5"),
      retryPolicyVersion = 1,
      recordVersion = 3L
    )

  When("the {word} executor receives references for {string}") { (mode: String, names: String) =>
    current.callbacks = execute(mode, names.split(",").toList.map(request))
  }

  private def execute(mode: String, references: List[ExecutionRequest]): List[Delivery] =
    (for
      recorded <- IO.ref(List.empty[Delivery])
      client = new CallbackClient:
        def deliver(d: Delivery): IO[DeliveryResult] =
          recorded.update(d :: _).as(DeliveryResult(DeliveryOutcome.DELIVERED))
      executor = new TenantExecutor(workers(mode), client)
      _     <- IO.parSequenceN(4)(references.map(executor.execute))
      calls <- recorded.get
    yield calls).unsafeRunSync()

  Then("only the matching tenant payloads {string} were delivered") { (names: String) =>
    val expected = names.split(",").toList
    assert(current.callbacks.map(_.payload).sorted == expected.sorted)
    assert(current.callbacks.forall(d => d.request.tenantId == PostgresUtils.tenants(d.payload).tenantId))
    assert(current.callbacks.map(_.key).distinct.size == expected.size)
  }

  When("the selected tenant resumes") {
    val repo = new TenantRepositoryDefault:
      override lazy val dataSource = PostgresUtils.dataSource
    repo.setStatus(current.currentTenant.tenantId, TenantStatus.ACTIVE).unsafeRunSync()
    ()
  }

  When("the consumer validates a {word} tenant reference") { (kind: String) =>
    val acme = request("acme")
    val json = ExecutionJson.encode(acme).toUTF8String
    val body = if kind == "missing" then json.replace("\"tenantId\":", "\"oldField\":") else json
    val key  = ExecutionJson.key(if kind == "mismatched" then request("globex") else acme)
    current.deliveries = ExecutionJson.verified(key.getBytes(UTF_8), body.getBytes(UTF_8)).toList
  }

  When("the {word} retention worker sweeps resolved records") { (mode: String) =>
    current.redacted =
      Some(new TenantScheduler(workers(mode)).redact(Instant.parse("2026-01-01T12:00:00Z"), 10).unsafeRunSync())
  }

  When("Globex receives the Acme outbox acknowledgement") {
    val repo = new OutboxRepositoryDefault:
      override lazy val database = PostgresUtils.database
      override lazy val tenant   = PostgresUtils.tenants("globex")
    val publication = Publication(UUID.fromString("88888888-8888-4888-8888-888888888888"), request("acme"))
    current.acknowledgements = if repo.acknowledge(publication).unsafeRunSync() then 1 else 0
  }

  Given("the shared relay has published both tenant references") {
    publish("shared")
    assert(current.acknowledgements == 2)
    assert(current.deliveries.map(_.tenantId).toSet == labels.map(PostgresUtils.tenants(_).tenantId).toSet)
  }

  Given("the previous executor completed deliveries for {string}") { (names: String) =>
    val expected = names.split(",").toList
    val ids      = expected.map(PostgresUtils.tenants(_).tenantId)
    val previous = execute("shared", current.deliveries.filter(r => ids.contains(r.tenantId)))
    assert(previous.map(_.payload).sorted == expected.sorted)
  }

  Given("the previous executor stopped after claiming both references") {
    current.callbacks = current.deliveries.map { reference =>
      val repository = new ExecutionRepositoryDefault:
        override lazy val database = PostgresUtils.database
        override lazy val tenant   = retryagain.domain.TenantContext(reference.tenantId)
      repository.claim(reference).unsafeRunSync().get
    }
  }

  When("a fresh executor replays the published references") {
    val replay = current.deliveries.reverse.map { original =>
      val bytes = ExecutionJson.encode(original).toArray
      ExecutionJson.verified(ExecutionJson.key(original).getBytes(UTF_8), bytes).get
    }
    assert(replay.size == 2)
    current.callbacks = execute("shared", replay)
  }

  When("the previous Acme executor reports completion through the Globex repository") {
    val repository = new ExecutionRepositoryDefault:
      override lazy val database = PostgresUtils.database
      override lazy val tenant   = PostgresUtils.tenants("globex")
    val delivery = current.callbacks.find(_.request.tenantId == PostgresUtils.tenants("acme").tenantId).get
    repository.complete(delivery, DeliveryResult(DeliveryOutcome.DELIVERED)).unsafeRunSync()
  }
