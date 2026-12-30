package retryagain.common.policy

import cats.effect.IO
import retryagain.domain.Scope
import retryagain.smithy.api.policy.*
import retryagain.smithy.api.receiver.ScopeName

trait PolicyRepository:
  def createPolicy(value: PolicyDefinition): IO[Option[PolicyResult]]
  def findPolicy(scope: Scope): IO[Option[PolicyResult]]
  def findAllPolicies(): IO[List[PolicyResult]]
  def updatePolicy(scope: Scope, value: PolicyDefinition): IO[Option[PolicyResult]]
  def deletePolicy(scope: Scope): IO[Boolean]
