package retryagain.management

import cats.effect.IO
import retryagain.common.alert.AlertService
import retryagain.smithy.api.alert.*
import java.util.UUID

trait AlertApiDefault extends AlertApi[IO]:
  lazy val service: AlertService
  def listAlertEvents(): IO[ListAlertEventsOutput]                = service.history().map(ListAlertEventsOutput(_))
  def listAlertRules(): IO[ListAlertRulesOutput]                  = service.list().map(ListAlertRulesOutput(_))
  def getAlertRule(id: UUID): IO[AlertRule]                       = service.get(id)
  def createAlertRule(definition: AlertDefinition): IO[AlertRule] = service.save(None, definition)
  def updateAlertRule(id: UUID, definition: AlertDefinition): IO[AlertRule] = service.save(Some(id), definition)
  def deleteAlertRule(id: UUID): IO[Unit]                                   = service.delete(id)
