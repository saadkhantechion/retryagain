package retryagain.common.callback

import cats.effect.IO
import retryagain.smithy.api.callback.*

import java.util.UUID

trait CallbackRepository:
  def createCallback(value: CallbackDefinition): IO[CallbackResult]
  def findCallback(id: UUID): IO[Option[CallbackResult]]
  def findAllCallbacks(): IO[List[CallbackResult]]
  def updateCallback(id: UUID, value: CallbackDefinition): IO[Option[CallbackResult]]
  def deleteCallback(id: UUID): IO[Boolean]
