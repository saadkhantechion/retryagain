package retryagain.transport

import cats.effect.IO
import com.typesafe.config.Config
import org.apache.kafka.clients.producer.KafkaProducer
import org.apache.kafka.clients.producer.ProducerRecord
import org.apache.kafka.common.serialization.StringSerializer
import retryagain.common.alert.AlertDispatch
import retryagain.common.execution.{Delivery, DeliveryOutcome, DeliveryResult}
import retryagain.smithy.api.callback.*
import software.amazon.awssdk.core.SdkBytes
import software.amazon.awssdk.core.exception.ApiCallTimeoutException
import software.amazon.awssdk.services.kinesis.model.PutRecordRequest

import software.amazon.awssdk.services.sqs.model.SendMessageRequest
import software.amazon.awssdk.services.sns.model.PublishRequest
import java.net.URI
import java.net.URLEncoder
import java.nio.charset.StandardCharsets
import java.net.http.HttpClient
import java.net.http.HttpRequest
import java.net.http.HttpResponse
import java.time.Duration
import java.util.concurrent.TimeoutException
import scala.util.Using

import retryagain.smithy.api.receiver.ExecutionRequest
import smithy4s.json.Json

final private case class OutboundMessage(
    endpoint: CallbackEndpoint,
    key: String,
    payload: String,
    nativeJson: Boolean,
    groupId: String,
    transaction: Option[ExecutionRequest]
):
  override def toString: String = s"OutboundMessage($key,[redacted])"

trait CallbackSender:
  lazy val destinations: Config
  lazy val http: HttpClient
  private val timeout = Duration.ofSeconds(15)

  private lazy val settings = new CallbackSettings(destinations)

  def deliver(d: Delivery): IO[DeliveryResult] =
    send(
      OutboundMessage(d.endpoint, d.key, d.payload, d.nativeJson, d.request.transactionUUID.toString, Some(d.request))
    )

  def notifyAlert(dispatch: AlertDispatch): IO[Boolean] =
    val msg = dispatch.event.message
    send(
      OutboundMessage(
        dispatch.endpoint,
        msg.eventId.toString,
        Json.writeBlob(msg).toUTF8String,
        true,
        msg.incidentId.toString,
        None
      )
    )
      .map(_.outcome == DeliveryOutcome.DELIVERED)

  private def send(d: OutboundMessage): IO[DeliveryResult] = d.endpoint match
    case CallbackEndpoint.NoopCase(_) => IO.pure(DeliveryResult(DeliveryOutcome.DELIVERED))
    case CallbackEndpoint.HttpCase(v) =>
      IO.defer {
        def scopeHeader(value: String): String =
          URLEncoder.encode(value, StandardCharsets.UTF_8).replace("+", "%20")
        val builder = HttpRequest
          .newBuilder(URI.create(v.url))
          .timeout(timeout)
          .header("Idempotency-Key", d.key)
          .header("Content-Type", if d.nativeJson then "application/json" else "text/plain; charset=utf-8")
        d.transaction.foreach { request =>
          builder
            .header("X-Transaction-UUID", request.transactionUUID.toString)
            .header("X-Transaction-Service", scopeHeader(request.transactionServiceName.value))
            .header("X-Transaction-Group", scopeHeader(request.transactionGroupName.value))
        }
        IO.blocking {
          settings.authorize(builder, v, http)
          builder.POST(HttpRequest.BodyPublishers.ofString(d.payload)).build()
        }.flatMap { request =>
          IO.fromCompletableFuture(IO(http.sendAsync(request, HttpResponse.BodyHandlers.discarding()))).map {
            response =>
              val code = response.statusCode()
              DeliveryResult(
                if code >= 200 && code < 300 then DeliveryOutcome.DELIVERED else DeliveryOutcome.FAILED,
                Some(code)
              )
          }
        }
      }
    case CallbackEndpoint.KafkaCase(v) =>
      IO.blocking {
        val props = settings.kafka(v)
        props.setProperty("acks", "all")
        props.setProperty("max.block.ms", "5000")
        props.setProperty("request.timeout.ms", "5000")
        props.setProperty("delivery.timeout.ms", "15000")
        Using.resource(new KafkaProducer[String, String](props, new StringSerializer(), new StringSerializer())) {
          producer =>
            producer.send(new ProducerRecord[String, String](v.topic, d.key, d.payload)).get()
        }
        DeliveryResult(DeliveryOutcome.DELIVERED)
      }
    case CallbackEndpoint.KinesisCase(v) =>
      aws { clients =>
        clients
          .kinesis(v)
          .putRecord(
            PutRecordRequest
              .builder()
              .streamName(v.streamName)
              .partitionKey(d.key)
              .data(SdkBytes.fromUtf8String(d.payload))
              .build()
          )
        ()
      }
    case CallbackEndpoint.SqsCase(v) =>
      aws { clients =>
        val request = SendMessageRequest.builder().queueUrl(v.queueUrl).messageBody(d.payload)
        if v.queueUrl.endsWith(".fifo") then
          request
            .messageGroupId(v.messageGroupId.getOrElse(d.groupId))
            .messageDeduplicationId(d.key)
        clients.sqs(v).sendMessage(request.build())
        ()
      }
    case CallbackEndpoint.SnsCase(v) =>
      aws { clients =>
        val request = PublishRequest.builder().topicArn(v.topicArn).message(d.payload)
        if v.topicArn.endsWith(".fifo") then
          request
            .messageGroupId(v.messageGroupId.getOrElse(d.groupId))
            .messageDeduplicationId(d.key)
        clients.sns(v).publish(request.build())
        ()
      }

  private def aws(send: AwsDestinations => Unit): IO[DeliveryResult] =
    IO.blocking {
      Using.Manager { use =>
        send(new AwsDestinations(destinations, use))
        DeliveryResult(DeliveryOutcome.DELIVERED)
      }.get
    }.handleErrorWith {
      case _: ApiCallTimeoutException => IO.raiseError(new TimeoutException())
      case other                      => IO.raiseError(other)
    }
