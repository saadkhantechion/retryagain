package retryagain.common.callback

import cats.effect.IO
import retryagain.smithy.api.callback.*

import java.util.UUID

trait CallbackService:
  def createCallback(definition: CallbackDefinition): IO[CallbackResult]
  def getCallback(id: UUID): IO[CallbackResult]
  def listCallbacks(): IO[List[CallbackResult]]
  def updateCallback(id: UUID, definition: CallbackDefinition): IO[CallbackResult]
  def deleteCallback(id: UUID): IO[Unit]
  def credentials: IO[List[CallbackCredential]]
  def testConnection(id: UUID): IO[TestCallbackConnectionOutput]
