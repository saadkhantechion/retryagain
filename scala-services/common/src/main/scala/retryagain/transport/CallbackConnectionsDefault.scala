package retryagain.transport

import cats.effect.IO
import com.typesafe.config.Config
import org.apache.kafka.clients.admin.Admin
import retryagain.common.callback.CallbackConnections
import retryagain.smithy.api.callback.*
import java.net.URI
import java.net.http.{HttpClient, HttpRequest, HttpResponse}
import java.time.Duration
import scala.util.Using
import software.amazon.awssdk.services.kinesis.model.DescribeStreamSummaryRequest
import software.amazon.awssdk.services.sqs.model.GetQueueAttributesRequest
import software.amazon.awssdk.services.sns.model.GetTopicAttributesRequest

trait CallbackConnectionsDefault extends CallbackConnections:
  lazy val destinations: Config
  private lazy val settings                     = new CallbackSettings(destinations)
  def credentials: IO[List[CallbackCredential]] = IO(settings.catalog)

  def test(endpoint: CallbackEndpoint): IO[TestCallbackConnectionOutput] = IO
    .blocking {
      def ok(detail: String) = TestCallbackConnectionOutput(true, detail)
      Using.Manager { use =>
        val aws = new AwsDestinations(destinations, use)
        endpoint match
          case CallbackEndpoint.NoopCase(_) => ok("No-op requires no connection.")
          case CallbackEndpoint.HttpCase(v) =>
            val client  = use(HttpClient.newBuilder().connectTimeout(Duration.ofSeconds(4)).build())
            val builder = HttpRequest.newBuilder(URI.create(v.url)).timeout(Duration.ofSeconds(8))
            settings.authorize(builder, v, client)
            val status = client
              .send(
                builder.method("HEAD", HttpRequest.BodyPublishers.noBody()).build(),
                HttpResponse.BodyHandlers.discarding()
              )
              .statusCode()
            TestCallbackConnectionOutput(
              status >= 200 && status < 300,
              s"HTTP HEAD returned $status. POST was not attempted."
            )
          case CallbackEndpoint.KafkaCase(v) =>
            val props = settings.kafka(v)
            props.setProperty("default.api.timeout.ms", "8000")
            props.setProperty("request.timeout.ms", "5000")
            val admin = Admin.create(props)
            try admin.describeTopics(java.util.List.of(v.topic)).allTopicNames().get()
            finally admin.close(Duration.ofSeconds(1))
            ok("Kafka topic metadata available.")
          case CallbackEndpoint.SqsCase(v) =>
            aws
              .sqs(v)
              .getQueueAttributes(
                GetQueueAttributesRequest.builder().queueUrl(v.queueUrl).attributeNamesWithStrings("QueueArn").build()
              )
            ok("SQS queue attributes available.")
          case CallbackEndpoint.SnsCase(v) =>
            aws.sns(v).getTopicAttributes(GetTopicAttributesRequest.builder().topicArn(v.topicArn).build())
            ok("SNS topic attributes available.")
          case CallbackEndpoint.KinesisCase(v) =>
            val summary = aws
              .kinesis(v)
              .describeStreamSummary(DescribeStreamSummaryRequest.builder().streamName(v.streamName).build())
            val active = summary.streamDescriptionSummary().streamStatusAsString() == "ACTIVE"
            TestCallbackConnectionOutput(
              active,
              if active then "Kinesis stream active." else "Kinesis stream is not active."
            )
      }.get
    }
    .handleError {
      case _: com.typesafe.config.ConfigException | _: IllegalArgumentException =>
        TestCallbackConnectionOutput(false, "Check credential reference, destination binding and transport settings.")
      case _ =>
        TestCallbackConnectionOutput(false, "Connection failed. Check reachability, credentials and read permissions.")
    }
