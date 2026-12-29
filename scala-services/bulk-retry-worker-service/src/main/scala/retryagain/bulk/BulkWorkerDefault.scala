package retryagain.bulk

import cats.effect.IO
import retryagain.common.bulk.{BulkWorkRepository, OutgoingBatch, Redelivery}
import retryagain.messaging.{IngressTopics, IngressWriter}
import retryagain.smithy.api.receiver.TransactionEnvelope
import retryagain.smithy.api.recovery.BulkRetryRequest
import smithy4s.Blob
import smithy4s.json.Json
import java.util.UUID
import scala.concurrent.duration.*

trait BulkWorkerDefault extends BulkWorker:
  lazy val repository: BulkWorkRepository
  lazy val writer: IngressWriter
  lazy val ingress: IngressTopics
  lazy val topic: String
  lazy val dlq: String

  def publishBatch: IO[Boolean] = repository.claim.flatMap {
    case None => IO.pure(false)
    case Some(OutgoingBatch(request, failed)) =>
      val headers = if failed then Map("reason" -> "BATCH_FAILED") else Map.empty[String, String]
      writer
        .send(if failed then dlq else topic, request.operationId.toString, Json.writeBlob(request).toArray, headers)
        .as(true)
  }

  def publishLetter: IO[Boolean] = repository.claimLetter.flatMap {
    case None => IO.pure(false)
    case Some(letter) =>
      val valid = Json
        .read[TransactionEnvelope](Blob(letter.body))
        .exists(e =>
          ingress.services.get(letter.topic).contains(e.transactionServiceName.value) && IngressTopics.key(
            e
          ) == letter.key
        )
      IO.raiseUnless(valid)(new IllegalArgumentException("Ingress mapping changed")) *>
        writer.send(letter.topic, letter.key, letter.body) *> repository.published(letter.id).as(true)
  }

  private def execute(req: BulkRetryRequest, retries: Int): IO[Unit] =
    repository.process(req).handleErrorWith {
      case e: java.sql.SQLException if Option(e.getSQLState).exists(s => s.startsWith("08") || s.startsWith("40")) =>
        IO.raiseError(e)
      case _: java.sql.SQLTransientException => repository.process(req)
      case _ if retries > 0                  => IO.sleep(1.second) *> execute(req, retries - 1)
      case _                                 => repository.fail(req)
    }

  private def indexIngress(r: BulkRecord): IO[Unit] =
    val reason = r.headers.get("reason").filter(_.matches("[A-Z_]{1,48}")).getOrElse("INVALID")
    val origin = for
      t <- r.headers.get("source-topic") if ingress.services.contains(t)
      p <- r.headers.get("source-partition").flatMap(_.toIntOption) if p >= 0
      o <- r.headers.get("source-offset").flatMap(_.toLongOption) if o >= 0
      if r.key == s"$t:$p:$o"
    yield t
    val replay = for
      t     <- origin if reason == "UNKNOWN_POLICY" || reason == "UNKNOWN_TRANSACTION"
      bytes <- Option(r.value) if bytes.length <= IngressTopics.maxBytes
      e     <- Json.read[TransactionEnvelope](Blob(bytes)).toOption
      if ingress.services(t) == e.transactionServiceName.value && !e.transactionGroupName.value.contains(0.toChar)
    yield Redelivery(UUID.randomUUID(), t, IngressTopics.key(e), bytes)
    repository.remember(if origin.isDefined then r.key else r.source, reason, None, replay)

  def consume(r: BulkRecord): IO[Unit] =
    if r.topic == ingress.dlq then indexIngress(r)
    else
      val parsed = Option(r.value)
        .flatMap(bytes => Json.read[BulkRetryRequest](Blob(bytes)).toOption)
        .filter(e => e.contractVersion == "1.0" && e.generation >= 0 && e.operationId.toString == r.key)
      if r.topic == topic then
        parsed match
          case Some(req) => execute(req, 2)
          case None      => writer.send(dlq, r.source, Array.emptyByteArray, Map("reason" -> "INVALID_BATCH"))
      else if r.topic == dlq then
        parsed match
          case Some(req) if r.headers.get("reason").contains("BATCH_FAILED") =>
            repository.remember(s"$topic:${req.operationId}:${req.generation}", "BATCH_FAILED", Some(req), None)
          case _ =>
            val source =
              if r.key.startsWith(topic + ":") && r.key.drop(topic.length + 1).matches("[0-9]+:[0-9]+") then r.key
              else r.source
            repository.remember(source, "INVALID_BATCH", None, None)
      else IO.raiseError(new IllegalArgumentException("Unexpected topic"))
