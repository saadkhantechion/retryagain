package retryagain.common

import cats.effect.IO
import retryagain.api.ScopeName
import retryagain.smithy.api.policy.*
import retryagain.domain.Scope

trait PolicyRepository:
  def createPolicy(value: PolicyDefinition): IO[Option[PolicyResult]]
  def findPolicy(scope: Scope): IO[Option[PolicyResult]]
  def updatePolicy(scope: Scope, value: PolicyDefinition): IO[Option[PolicyResult]]
  def deletePolicy(scope: Scope): IO[Boolean]
