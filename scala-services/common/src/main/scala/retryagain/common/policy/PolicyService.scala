package retryagain.common.policy

import cats.effect.IO
import retryagain.smithy.api.policy.*
import retryagain.smithy.api.receiver.ScopeName

trait PolicyService:
  def createPolicy(definition: PolicyDefinition): IO[PolicyResult]
  def getPolicy(serviceName: ScopeName, groupName: ScopeName): IO[PolicyResult]
  def listPolicies(): IO[List[PolicyResult]]
  def updatePolicy(serviceName: ScopeName, groupName: ScopeName, definition: PolicyDefinition): IO[PolicyResult]
  def deletePolicy(serviceName: ScopeName, groupName: ScopeName): IO[Unit]
