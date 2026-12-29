package retryagain.management

import cats.effect.IO
import retryagain.common.callback.CallbackService
import retryagain.smithy.api.callback.*

import java.util.UUID

trait CallbackApiDefault extends CallbackApi[IO]:
  lazy val service: CallbackService

  def createCallback(definition: CallbackDefinition): IO[CallbackResult] =
    service.createCallback(definition)

  def getCallback(id: UUID): IO[CallbackResult] =
    service.getCallback(id)

  def listCallbacks(): IO[ListCallbacksResult] =
    service.listCallbacks().map(ListCallbacksResult(_))

  def updateCallback(id: UUID, definition: CallbackDefinition): IO[CallbackResult] =
    service.updateCallback(id, definition)

  def deleteCallback(id: UUID): IO[Unit] =
    service.deleteCallback(id)

  def listCallbackCredentials(): IO[ListCallbackCredentialsOutput] =
    service.credentials.map(ListCallbackCredentialsOutput(_))
  def testCallbackConnection(id: UUID): IO[TestCallbackConnectionOutput] = service.testConnection(id)
