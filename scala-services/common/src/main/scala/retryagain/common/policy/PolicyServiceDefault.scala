package retryagain.common.policy

import retryagain.common.callback.CallbackService
import retryagain.common.database.Storage

import cats.effect.IO
import retryagain.domain.Scope
import retryagain.smithy.api.callback.CallbackNotFound
import retryagain.smithy.api.policy.*
import retryagain.smithy.api.receiver.ScopeName

trait PolicyServiceDefault extends PolicyService:
  lazy val repository: PolicyRepository
  lazy val callbacks: CallbackService

  private def validCalendar(c: BusinessCalendar): Boolean =
    val days                 = c.weekdays
    val holidays             = c.holidays.getOrElse(Nil)
    def clock(value: String) = value.matches("([01][0-9]|2[0-3]):[0-5][0-9]")
    java.time.ZoneId.getAvailableZoneIds.contains(c.timeZone) &&
    (c.timeZone == "UTC" || c.timeZone.contains("/")) &&
    days.nonEmpty && days.size <= 7 && days.distinct == days && days.forall(d => d >= 1 && d <= 7) &&
    clock(c.opensAt) && clock(c.closesAt) && c.opensAt < c.closesAt &&
    holidays.distinct == holidays && holidays.forall(d =>
      d.matches("[0-9]{4}-[0-9]{2}-[0-9]{2}") &&
        scala.util.Try(java.time.LocalDate.parse(d)).toOption.exists(_.getYear > 0)
    )

  private def validate(definition: PolicyDefinition): IO[Unit] =
    val valid = definition.retryInterval match
      case RetryInterval.ManualCase(_) => true
      case RetryInterval.SequenceCase(v) =>
        v.delaysSeconds.size == definition.retryCount && v.delaysSeconds.forall(_ > 0)
      case RetryInterval.FixedCase(v) => v.intervalSeconds > 0
      case RetryInterval.BackoffCase(v) =>
        v.initialDelaySeconds > 0 && v.multiplier > 1 && v.maxDelaySeconds >= v.initialDelaySeconds
    for
      _ <- IO.raiseUnless(
        valid && definition.businessCalendar.forall(
          validCalendar
        ) && definition.retryCount > 0 && definition.retryExpirySeconds.forall(_ > 0) &&
          !definition.transactionServiceName.value.isBlank && !definition.transactionGroupName.value.isBlank
      )(InvalidConfiguration())
      _ <- callbacks.getCallback(definition.callbackId)
    yield ()

  def createPolicy(definition: PolicyDefinition): IO[PolicyResult] =
    validate(definition) *> Storage(repository.createPolicy(definition), CallbackNotFound())
      .flatMap(IO.fromOption(_)(PolicyConflict()))

  def getPolicy(serviceName: ScopeName, groupName: ScopeName): IO[PolicyResult] =
    Storage(repository.findPolicy(Scope(serviceName.value, groupName.value)))
      .flatMap(IO.fromOption(_)(PolicyNotFound()))

  def listPolicies(): IO[List[PolicyResult]] =
    Storage(repository.findAllPolicies())

  def updatePolicy(serviceName: ScopeName, groupName: ScopeName, definition: PolicyDefinition): IO[PolicyResult] =
    IO.raiseUnless(
      serviceName == definition.transactionServiceName &&
        groupName == definition.transactionGroupName
    )(InvalidConfiguration()) *>
      validate(definition) *>
      Storage(repository.updatePolicy(Scope(serviceName.value, groupName.value), definition), CallbackNotFound())
        .flatMap(IO.fromOption(_)(PolicyNotFound()))

  def deletePolicy(serviceName: ScopeName, groupName: ScopeName): IO[Unit] =
    Storage(repository.deletePolicy(Scope(serviceName.value, groupName.value)), PolicyConflict())
      .flatMap(deleted => IO.raiseUnless(deleted)(PolicyNotFound()))
