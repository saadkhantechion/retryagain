package retryagain.transport

import com.typesafe.config.{Config, ConfigUtil}
import java.net.URI
import java.time.Duration
import scala.util.Using
import software.amazon.awssdk.auth.credentials.ProfileCredentialsProvider
import software.amazon.awssdk.core.client.config.ClientOverrideConfiguration
import software.amazon.awssdk.regions.Region
import software.amazon.awssdk.services.kinesis.KinesisClient
import software.amazon.awssdk.services.sqs.SqsClient
import software.amazon.awssdk.services.sns.SnsClient
import retryagain.smithy.api.callback.*

final class AwsDestinations(config: Config, use: Using.Manager):
  private val options = ClientOverrideConfiguration.builder().apiCallTimeout(Duration.ofSeconds(12)).build()
  private def credentials(ref: Option[String]) = ref.map { name =>
    use(ProfileCredentialsProvider.create(config.getString(ConfigUtil.joinPath("profiles", name))))
  }
  private def overrideUri(service: String): Option[URI] =
    val key = "endpoints." + service
    Option.when(config.hasPath(key)) {
      val uri = URI.create(config.getString(key))
      require(uri.getHost != null && uri.getUserInfo == null && uri.getFragment == null && uri.getQuery == null)
      require(
        uri.getScheme == "https" || (uri.getScheme == "http" && config.hasPath("allowLocalHttp") && config.getBoolean(
          "allowLocalHttp"
        ))
      )
      uri
    }
  def kinesis(v: KinesisDestination): KinesisClient =
    val builder = KinesisClient.builder().region(Region.of(v.region)).overrideConfiguration(options)
    credentials(v.roleRef).foreach(p => builder.credentialsProvider(p))
    overrideUri("kinesis").foreach(uri => builder.endpointOverride(uri))
    use(builder.build())
  def sqs(v: SqsDestination): SqsClient =
    val builder = SqsClient.builder().region(Region.of(v.region)).overrideConfiguration(options)
    credentials(v.roleRef).foreach(p => builder.credentialsProvider(p))
    overrideUri("sqs").foreach(uri => builder.endpointOverride(uri))
    use(builder.build())
  def sns(v: SnsDestination): SnsClient =
    val builder = SnsClient.builder().region(Region.of(v.region)).overrideConfiguration(options)
    credentials(v.roleRef).foreach(p => builder.credentialsProvider(p))
    overrideUri("sns").foreach(uri => builder.endpointOverride(uri))
    use(builder.build())
