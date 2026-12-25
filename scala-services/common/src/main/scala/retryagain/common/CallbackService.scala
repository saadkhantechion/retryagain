package retryagain.common

import cats.effect.IO
import java.util.UUID
import retryagain.smithy.api.callback.*

trait CallbackService:
  def createCallback(definition: CallbackDefinition): IO[CallbackResult]
  def getCallback(id: UUID): IO[CallbackResult]
  def updateCallback(id: UUID, definition: CallbackDefinition): IO[CallbackResult]
  def deleteCallback(id: UUID): IO[Unit]
