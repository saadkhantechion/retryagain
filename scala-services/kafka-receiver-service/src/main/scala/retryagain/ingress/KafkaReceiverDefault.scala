package retryagain.ingress

import cats.effect.IO
import retryagain.common.transaction.FailedTransactionService
import retryagain.contracts.OriginalJson
import retryagain.messaging.{IngressTopics, IngressWriter}
import retryagain.smithy.api.receiver.*
import smithy4s.Blob
import smithy4s.json.Json
import java.nio.ByteBuffer
import java.nio.charset.StandardCharsets.UTF_8
import scala.concurrent.duration.FiniteDuration
import scala.util.Try

trait KafkaReceiverDefault extends KafkaReceiver:
  lazy val service: FailedTransactionService
  lazy val topics: IngressTopics
  lazy val writer: IngressWriter
  lazy val retries: Int
  lazy val delay: FiniteDuration

  private def reject(r: IngressRecord, reason: String): IO[Unit] =
    val raw = Option(r.value).filter(_.length <= IngressTopics.maxBytes).getOrElse(Array.emptyByteArray)
    val headers = Map(
      "reason"           -> reason,
      "source-topic"     -> r.topic,
      "source-partition" -> r.partition.toString,
      "source-offset"    -> r.offset.toString
    )
    writer.send(topics.dlq, r.toString, raw, headers) *> IO.println(s"Rejected $r ($reason)")

  private def submit(r: IngressRecord, e: TransactionEnvelope, original: OriginalJson, remaining: Int): IO[Unit] =
    service.submit(e, original).void.handleErrorWith {
      case _: UnknownTransaction if remaining > 0 =>
        IO.sleep(delay) *> submit(r, e, original, remaining - 1)
      case _: UnknownTransaction => reject(r, "UNKNOWN_TRANSACTION")
      case _: InvalidMessage     => reject(r, "INVALID")
      case _: PayloadConflict    => reject(r, "CONFLICT")
      case _: UnknownPolicy      => reject(r, "UNKNOWN_POLICY")
      case error                 => IO.raiseError(error)
    }

  private def handle(r: IngressRecord): IO[Unit] =
    if r.value == null then reject(r, "INVALID")
    else if r.value.length > IngressTopics.maxBytes then reject(r, "TOO_LARGE")
    else
      val parsed = for
        raw      <- Try(UTF_8.newDecoder().decode(ByteBuffer.wrap(r.value)).toString).toOption
        envelope <- Json.read[TransactionEnvelope](Blob(r.value)).toOption
        if envelope.contractVersion == ReceiverService.version && !envelope.transactionServiceName.value.isBlank &&
          !envelope.transactionGroupName.value.isBlank
      yield (raw, envelope)
      parsed match
        case None => reject(r, "INVALID")
        case Some((raw, e)) =>
          val name = e.transactionServiceName.value
          if !topics.services.get(r.topic).contains(name) then reject(r, "FORBIDDEN")
          else if !java.util.Arrays.equals(r.key, IngressTopics.key(e).getBytes(UTF_8)) then reject(r, "INVALID_KEY")
          else submit(r, e, OriginalJson(raw, name), retries)

  // A failed write or DLQ send fails the stream before offset commit.
  def process(record: IngressRecord, commit: IO[Unit]): IO[Unit] = IO.defer(handle(record)) *> commit
