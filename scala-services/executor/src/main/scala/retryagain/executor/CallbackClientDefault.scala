package retryagain.executor

import cats.effect.IO
import com.typesafe.config.Config
import com.typesafe.config.ConfigUtil
import org.apache.kafka.clients.producer.KafkaProducer
import org.apache.kafka.clients.producer.ProducerRecord
import org.apache.kafka.common.serialization.StringSerializer
import retryagain.common.*
import retryagain.smithy.api.callback.*
import software.amazon.awssdk.auth.credentials.ProfileCredentialsProvider
import software.amazon.awssdk.core.SdkBytes
import software.amazon.awssdk.core.client.config.ClientOverrideConfiguration
import software.amazon.awssdk.core.exception.ApiCallTimeoutException
import software.amazon.awssdk.regions.Region
import software.amazon.awssdk.services.kinesis.KinesisClient
import software.amazon.awssdk.services.kinesis.model.PutRecordRequest

import java.net.URI
import java.net.http.HttpClient
import java.net.http.HttpRequest
import java.net.http.HttpResponse
import java.time.Duration
import java.util.Properties
import java.util.concurrent.TimeoutException
import scala.util.Using

trait CallbackClientDefault extends CallbackClient:
  lazy val shared: Boolean
  private def settings(d: Delivery): Config =
    if shared then destinations.getConfig(ConfigUtil.joinPath("tenants", d.request.tenantId.toString))
    else destinations

  lazy val destinations: Config
  lazy val http: HttpClient
  private val timeout = Duration.ofSeconds(15)

  def deliver(d: Delivery): IO[DeliveryResult] = d.endpoint match
    case CallbackEndpoint.HttpCase(v) =>
      IO.defer {
        val builder = HttpRequest
          .newBuilder(URI.create(v.url))
          .timeout(timeout)
          .header("Idempotency-Key", d.key)
          .header("X-Transaction-UUID", d.request.transactionUUID.toString)
          .header("Content-Type", if d.nativeJson then "application/json" else "text/plain; charset=utf-8")
        v.authRef.foreach { ref =>
          val auth = settings(d).getConfig(ConfigUtil.joinPath("http", ref))
          require(v.url == auth.getString("url") && URI.create(v.url).getScheme == "https")
          builder.header("Authorization", auth.getString("authorization"))
        }
        val request = builder.POST(HttpRequest.BodyPublishers.ofString(d.payload)).build()
        IO.fromCompletableFuture(IO(http.sendAsync(request, HttpResponse.BodyHandlers.discarding()))).map { response =>
          val code = response.statusCode()
          DeliveryResult(
            if code >= 200 && code < 300 then DeliveryOutcome.DELIVERED else DeliveryOutcome.FAILED,
            Some(code)
          )
        }
      }
    case CallbackEndpoint.KafkaCase(v) =>
      IO.blocking {
        val props = new Properties()
        props.setProperty("bootstrap.servers", settings(d).getString(ConfigUtil.joinPath("kafka", v.clusterRef)))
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
      IO.blocking {
        Using.Manager { use =>
          val builder = KinesisClient
            .builder()
            .region(Region.of(v.region))
            .overrideConfiguration(ClientOverrideConfiguration.builder().apiCallTimeout(timeout).build())
          require(!shared || v.roleRef.isDefined, "Shared delivery requires a tenant profile")
          v.roleRef.foreach { ref =>
            val profile = settings(d).getString(ConfigUtil.joinPath("profiles", ref))
            builder.credentialsProvider(use(ProfileCredentialsProvider.create(profile)))
          }
          val client = use(builder.build())
          client.putRecord(
            PutRecordRequest
              .builder()
              .streamName(v.streamName)
              .partitionKey(d.key)
              .data(SdkBytes.fromUtf8String(d.payload))
              .build()
          )
          DeliveryResult(DeliveryOutcome.DELIVERED)
        }.get
      }.handleErrorWith {
        case _: ApiCallTimeoutException => IO.raiseError(new TimeoutException())
        case other                      => IO.raiseError(other)
      }
