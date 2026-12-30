package retryagain.common.callback

import retryagain.common.database.Storage

import cats.effect.IO
import retryagain.smithy.api.callback.*

import java.net.URI
import java.util.UUID
import scala.util.Try

trait CallbackServiceDefault extends CallbackService:
  lazy val repository: CallbackRepository

  private def alias(value: String): Boolean = value.matches("[A-Za-z0-9_.-]{1,128}")
  private val credentialParameters = Set(
    "access_token",
    "token",
    "key",
    "api_key",
    "api-key",
    "apikey",
    "password",
    "secret",
    "signature",
    "x-amz-signature",
    "authorization",
    "client_secret"
  )
  private def safeQuery(uri: URI): Boolean = Option(uri.getRawQuery).forall { query =>
    query.split("[&;]").forall { item =>
      val key = java.net.URLDecoder.decode(item.takeWhile(_ != '='), java.nio.charset.StandardCharsets.UTF_8)
      !credentialParameters.contains(key.toLowerCase(java.util.Locale.ROOT))
    }
  }

  private def broker(address: String): Boolean =
    Try(URI.create("kafka://" + address.trim)).toOption.exists { uri =>
      uri.getHost != null && uri.getPort > 0 && uri.getPort <= 65535 &&
      uri.getRawUserInfo == null && uri.getRawPath.isEmpty && uri.getRawQuery == null && uri.getRawFragment == null
    }

  private def messagingDestination(
      target: String,
      region: String,
      role: Option[String],
      group: Option[String],
      queue: Boolean
  ): Boolean =
    val partition =
      if region.startsWith("cn-") then "aws-cn" else if region.startsWith("us-gov-") then "aws-us-gov" else "aws"
    val suffix  = if partition == "aws-cn" then "amazonaws.com.cn" else "amazonaws.com"
    val prefix  = if queue then s"https://sqs.$region.$suffix/" else s"arn:$partition:sns:$region:"
    val pattern = if queue then "[0-9]{12}/" else "[0-9]{12}:"
    region.matches("[a-z]{2}(-[a-z]+)+-[0-9]+") && target.startsWith(prefix) &&
    target.substring(prefix.length).matches(pattern + "[A-Za-z0-9_-]+([.]fifo)?") &&
    target.length - prefix.length - 13 <= (if queue then 80 else 256) &&
    role.forall(alias) && group.forall(g => target.endsWith(".fifo") && g.matches("[!-~]{1,128}"))

  private def validate(definition: CallbackDefinition): IO[Unit] =
    val valid = definition.endpoint match
      case CallbackEndpoint.NoopCase(_) => true
      case CallbackEndpoint.HttpCase(v) =>
        Try(URI.create(v.url)).toOption.exists { uri =>
          val http = "http".equalsIgnoreCase(uri.getScheme) || "https".equalsIgnoreCase(uri.getScheme)
          http && uri.getHost != null && uri.getUserInfo == null &&
          uri.getPort != 0 && uri.getPort <= 65535 && uri.getFragment == null && safeQuery(uri) &&
          v.authRef.forall(ref => alias(ref) && uri.getScheme == "https")
        }
      case CallbackEndpoint.KafkaCase(v) =>
        val validCluster = (v.clusterRef, v.bootstrapServers) match
          case (Some(ref), None) => alias(ref) && v.securityProtocol.isEmpty && v.authRef.isEmpty
          case (None, Some(servers)) =>
            servers
              .split(",", -1)
              .forall(broker) && ((v.authRef.isEmpty && v.securityProtocol.forall(Set("PLAINTEXT", "SSL"))) ||
              (v.authRef.exists(alias) && v.securityProtocol.exists(Set("SSL", "SASL_SSL"))))
          case _ => false
        validCluster && v.topic.matches("[A-Za-z0-9._-]{1,249}") && v.topic != "." && v.topic != ".."
      case CallbackEndpoint.SqsCase(v) => messagingDestination(v.queueUrl, v.region, v.roleRef, v.messageGroupId, true)
      case CallbackEndpoint.SnsCase(v) => messagingDestination(v.topicArn, v.region, v.roleRef, v.messageGroupId, false)
      case CallbackEndpoint.KinesisCase(v) =>
        !v.streamName.isBlank && v.region.matches("[a-z]{2}(-[a-z]+)+-[0-9]+") && v.roleRef.forall(alias)
    IO.raiseWhen(definition.name.isBlank || !valid)(InvalidConfiguration())

  def createCallback(definition: CallbackDefinition): IO[CallbackResult] =
    validate(definition) *> Storage(repository.createCallback(definition))

  def getCallback(id: UUID): IO[CallbackResult] =
    Storage(repository.findCallback(id))
      .flatMap(IO.fromOption(_)(CallbackNotFound()))

  def listCallbacks(): IO[List[CallbackResult]] =
    Storage(repository.findAllCallbacks())

  def updateCallback(id: UUID, definition: CallbackDefinition): IO[CallbackResult] =
    validate(definition) *>
      Storage(repository.updateCallback(id, definition))
        .flatMap(IO.fromOption(_)(CallbackNotFound()))

  def deleteCallback(id: UUID): IO[Unit] =
    Storage(repository.deleteCallback(id), CallbackConflict())
      .flatMap(deleted => IO.raiseUnless(deleted)(CallbackNotFound()))

  lazy val connections: CallbackConnections
  def credentials: IO[List[CallbackCredential]] = connections.credentials
  def testConnection(id: UUID): IO[TestCallbackConnectionOutput] =
    getCallback(id).flatMap(result => connections.test(result.callback.endpoint))
