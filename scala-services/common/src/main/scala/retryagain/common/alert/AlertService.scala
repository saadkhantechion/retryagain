package retryagain.common.alert

import cats.effect.IO
import retryagain.smithy.api.alert.*
import java.util.UUID

trait AlertService:
  def save(id: Option[UUID], definition: AlertDefinition): IO[AlertRule]
  def get(id: UUID): IO[AlertRule]
  def list(): IO[List[AlertRule]]
  def delete(id: UUID): IO[Unit]
  def history(): IO[List[AlertEvent]]
