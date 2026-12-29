package retryagain.common.alert

import retryagain.common.database.Storage

import cats.effect.IO
import retryagain.smithy.api.alert.*
import java.util.UUID
import retryagain.smithy.api.callback.CallbackNotFound

trait AlertServiceDefault extends AlertService:
  lazy val repository: AlertRepository
  def save(id: Option[UUID], definition: AlertDefinition): IO[AlertRule] =
    def label(s: String) = s.nonEmpty && s.trim == s && s.length <= 128 && !s.exists(_.isControl)
    val d                = definition
    val valid = label(d.name) && d.threshold > 0 && d.transactionServiceName.forall(label) &&
      d.transactionGroupName.forall(label) && (d.transactionGroupName.isEmpty || d.transactionServiceName.isDefined) &&
      d.escalationAfterSeconds.isDefined == d.escalationCallbackId.isDefined && d.escalationAfterSeconds.forall(_ > 0)
    IO.raiseUnless(valid)(InvalidAlertRule()) *>
      Storage(repository.save(id, d), CallbackNotFound()).flatMap(IO.fromOption(_)(AlertRuleNotFound()))
  def get(id: UUID): IO[AlertRule] = Storage(repository.find(id)).flatMap(IO.fromOption(_)(AlertRuleNotFound()))
  def list(): IO[List[AlertRule]]  = Storage(repository.list())
  def delete(id: UUID): IO[Unit] = Storage(repository.delete(id)).flatMap(ok => IO.raiseUnless(ok)(AlertRuleNotFound()))
  def history(): IO[List[AlertEvent]] = Storage(repository.history())
