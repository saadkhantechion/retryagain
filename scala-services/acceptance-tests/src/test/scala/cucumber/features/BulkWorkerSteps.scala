package cucumber.features

import cats.effect.IO
import cats.effect.unsafe.implicits.global
import cucumber.state.ScenarioState.current
import cucumber.utils.PostgresUtils
import io.cucumber.scala.{EN, ScalaDsl}
import retryagain.bulk.{BulkRecord, BulkRetryRegistryDefault}
import retryagain.messaging.{IngressTopics, IngressWriter}
import retryagain.smithy.api.recovery.BulkRetryRequest
import smithy4s.json.Json

class BulkWorkerSteps extends ScalaDsl with EN:
  private def bulkRegistry = registryFor(PostgresUtils.dataSource)
  private def registryFor(source: javax.sql.DataSource) = new BulkRetryRegistryDefault:
    override lazy val dataSource = source
    override lazy val topic      = "bulk"
    override lazy val dlq        = "bulk.dlq"
    override lazy val ingress    = IngressTopics(Map("billing" -> "BillingService"), "billing.dlq")
    override lazy val writer: IngressWriter = new IngressWriter:
      def send(topic: String, key: String, value: Array[Byte], headers: Map[String, String]): IO[Unit] = IO {
        current.ingressEvents :+= topic
      }

  Given("the load batch settings for confirmation") { () =>
    current.management.request.payload =
      s"""{"reason":"Load check","batchSize":${LoadProbe.bulkBatch},"delayMillis":0}"""
  }
  When("the bulk worker drains the load sample") { () =>
    val batch = LoadProbe.bulkBatch
    LoadProbe.pooled { source =>
      val worker = registryFor(source)
      LoadProbe.measure("bulk", LoadProbe.batches(batch), 1) { generation =>
        worker.worker
          .consume(reference(generation))
          .map(_ => (math.min(batch, LoadProbe.rows - generation * batch), ()))
      }
    }
    ()
  }
  Then("each load identity has one audited replay") { () =>
    PostgresUtils.verifyLoad(LoadProbe.rows, "PENDING", 1)
    assert(PostgresUtils.count("recovery_audit") == LoadProbe.rows)
    PostgresUtils.verifyBatches(LoadProbe.rows, LoadProbe.batches(LoadProbe.bulkBatch))
  }

  private def reference(generation: Int): BulkRecord =
    val req = BulkRetryRequest("1.0", current.bulkId, generation.toLong)
    BulkRecord("bulk", 0, 1L, current.bulkId.toString, Json.writeBlob(req).toArray, Map.empty)
  private def process(generation: Int): Unit =
    bulkRegistry.worker.consume(reference(generation)).unsafeRunSync()

  Given("the worker already processed generation {int}")((n: Int) => process(n))
  When("the worker consumes bulk generation {int}")((n: Int) => process(n))
  When("the worker publishes the next batch")(assert(bulkRegistry.worker.publishBatch.unsafeRunSync()))
  When("the worker republishes an approved letter")(assert(bulkRegistry.worker.publishLetter.unsafeRunSync()))
  Given("the operator requests bulk {word}") { (mode: String) =>
    val req = current.management.request
    req.url = s"/management/bulk-retries/${current.bulkId}"
    req.payload = ""
    req.method = "GET"
    if mode == "LIST" then req.url = "/management/bulk-retries"
    else if mode != "DETAIL" then
      req.method = "POST"
      req.url += "/control"
      val revision = if mode == "RESUME" then 1 else 0
      req.payload = s"""{"command":"$mode","revision":$revision,"reason":"Maintenance"}"""
  }
  Given("the operation was paused") {
    PostgresUtils.executeInsert("""UPDATE bulk_retry SET status='PAUSED',revision=1,control_revision=1;
      DELETE FROM bulk_outbox;""")
  }
  Given("the operator requests a dead letter replay") {
    current.management.request.url = "/management/dead-letters/00000000-0000-4000-8000-000000000001/redrive"
    current.management.request.payload = """{"reason":"Fixed registration"}"""
  }
  When("the worker indexes an ingress rejection for {word}") { (reason: String) =>
    val json = """{"transactionServiceName":"BillingService","transactionGroupName":"Invoices","contractVersion":"1.0",
      "transactionTimestamp":"2026-01-01T00:00:00Z","transactionUUID":"459d4063-fbae-41d5-96cf-9b70aa90f311","transactionStatus":"SUCCESS"}"""
    val headers =
      Map("source-topic" -> "billing", "source-partition" -> "0", "source-offset" -> "44", "reason" -> reason)
    bulkRegistry.worker
      .consume(
        BulkRecord(
          "billing.dlq",
          0,
          2L,
          "billing:0:44",
          json.getBytes(java.nio.charset.StandardCharsets.UTF_8),
          headers
        )
      )
      .unsafeRunSync()
  }

  Given("the worker exhausted processing retries") {
    bulkRegistry.repository.fail(BulkRetryRequest("1.0", current.bulkId, 0L)).unsafeRunSync()
  }
  private def indexFailed(): Unit =
    val request = BulkRetryRequest("1.0", current.bulkId, 1L)
    bulkRegistry.worker
      .consume(
        BulkRecord(
          "bulk.dlq",
          0,
          1L,
          current.bulkId.toString,
          Json.writeBlob(request).toArray,
          Map("reason" -> "BATCH_FAILED")
        )
      )
      .unsafeRunSync()
  When("the worker indexes the failed batch")(indexFailed())
  Given("the failed batch is available for replay") {
    indexFailed()
    PostgresUtils.executeInsert("UPDATE dead_letters SET letter_id='00000000-0000-4000-8000-000000000001';")
  }
  When("the worker receives an invalid bulk reference") {
    bulkRegistry.worker.consume(BulkRecord("bulk", 0, 1L, "invalid", Array.emptyByteArray, Map.empty)).unsafeRunSync()
  }
  When("the worker purges expired replay payloads") {
    bulkRegistry.repository.expire.unsafeRunSync()
  }
