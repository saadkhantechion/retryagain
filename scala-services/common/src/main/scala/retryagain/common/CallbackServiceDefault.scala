package retryagain.common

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

  private def validate(definition: CallbackDefinition): IO[Unit] =
    val valid = definition.endpoint match
      case CallbackEndpoint.HttpCase(v) =>
        Try(URI.create(v.url)).toOption.exists { uri =>
          val http = "http".equalsIgnoreCase(uri.getScheme) || "https".equalsIgnoreCase(uri.getScheme)
          http && uri.getHost != null && uri.getUserInfo == null &&
          uri.getPort != 0 && uri.getPort <= 65535 && uri.getFragment == null && safeQuery(uri) &&
          v.authRef.forall(ref => alias(ref) && uri.getScheme == "https")
        }
      case CallbackEndpoint.KafkaCase(v) => alias(v.clusterRef) && !v.topic.isBlank
      case CallbackEndpoint.KinesisCase(v) =>
        !v.streamName.isBlank && !v.region.isBlank && v.roleRef.forall(alias)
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
