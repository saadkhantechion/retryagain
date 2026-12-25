package retryagain.common

import cats.effect.IO
import retryagain.smithy.api.callback.*

import java.net.URI
import java.util.UUID
import scala.util.Try

trait CallbackServiceDefault extends CallbackService:
  lazy val repository: CallbackRepository

  private def validate(definition: CallbackDefinition): IO[Unit] =
    val valid = definition.endpoint match
      case CallbackEndpoint.HttpCase(v) =>
        Try(URI.create(v.url)).toOption.exists { uri =>
          val http = "http".equalsIgnoreCase(uri.getScheme) || "https".equalsIgnoreCase(uri.getScheme)
          http && uri.getHost != null && uri.getUserInfo == null &&
          uri.getPort != 0 && uri.getPort <= 65535
        } && v.authRef.forall(!_.isBlank)
      case CallbackEndpoint.KafkaCase(v) => !v.clusterRef.isBlank && !v.topic.isBlank
      case CallbackEndpoint.KinesisCase(v) =>
        !v.streamName.isBlank && !v.region.isBlank && v.roleRef.forall(!_.isBlank)
    IO.raiseWhen(definition.name.isBlank || !valid)(InvalidConfiguration())

  def createCallback(definition: CallbackDefinition): IO[CallbackResult] =
    validate(definition) *> Storage(repository.createCallback(definition))

  def getCallback(id: UUID): IO[CallbackResult] =
    Storage(repository.findCallback(id))
      .flatMap(IO.fromOption(_)(CallbackNotFound()))

  def updateCallback(id: UUID, definition: CallbackDefinition): IO[CallbackResult] =
    validate(definition) *>
      Storage(repository.updateCallback(id, definition))
        .flatMap(IO.fromOption(_)(CallbackNotFound()))

  def deleteCallback(id: UUID): IO[Unit] =
    Storage(repository.deleteCallback(id), CallbackConflict())
      .flatMap(deleted => IO.raiseUnless(deleted)(CallbackNotFound()))
