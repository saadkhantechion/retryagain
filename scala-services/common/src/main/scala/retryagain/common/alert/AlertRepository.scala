package retryagain.common.alert

import cats.effect.IO
import retryagain.smithy.api.alert.*
import java.util.UUID
import retryagain.smithy.api.callback.CallbackEndpoint
import java.time.Instant

final case class AlertDispatch(event: AlertEvent, endpoint: CallbackEndpoint)

trait AlertRepository:
  def save(id: Option[UUID], definition: AlertDefinition): IO[Option[AlertRule]]
  def find(id: UUID): IO[Option[AlertRule]]
  def list(): IO[List[AlertRule]]
  def delete(id: UUID): IO[Boolean]
  def history(): IO[List[AlertEvent]]
  def evaluate(now: Instant): IO[Unit]
  def claim(now: Instant): IO[Option[AlertDispatch]]
  def finish(event: AlertEvent, delivered: Boolean, now: Instant): IO[Unit]
