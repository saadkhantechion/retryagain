package retryagain.management

import cats.effect.IO
import java.util.UUID
import retryagain.smithy.api.callback.*
import retryagain.common.CallbackService

trait CallbackApiDefault extends CallbackApi[IO]:
  lazy val service: CallbackService

  def createCallback(definition: CallbackDefinition): IO[CallbackResult] =
    service.createCallback(definition)

  def getCallback(id: UUID): IO[CallbackResult] =
    service.getCallback(id)

  def updateCallback(id: UUID, definition: CallbackDefinition): IO[CallbackResult] =
    service.updateCallback(id, definition)

  def deleteCallback(id: UUID): IO[Unit] =
    service.deleteCallback(id)
