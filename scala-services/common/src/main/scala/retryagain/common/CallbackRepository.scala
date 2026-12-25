package retryagain.common

import cats.effect.IO
import java.util.UUID
import retryagain.smithy.api.callback.*

trait CallbackRepository:
  def createCallback(value: CallbackDefinition): IO[CallbackResult]
  def findCallback(id: UUID): IO[Option[CallbackResult]]
  def updateCallback(id: UUID, value: CallbackDefinition): IO[Option[CallbackResult]]
  def deleteCallback(id: UUID): IO[Boolean]
