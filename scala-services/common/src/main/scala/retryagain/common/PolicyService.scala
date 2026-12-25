package retryagain.common

import cats.effect.IO
import retryagain.api.ScopeName
import retryagain.smithy.api.policy.*

trait PolicyService:
  def createPolicy(definition: PolicyDefinition): IO[PolicyResult]
  def getPolicy(serviceName: ScopeName, groupName: ScopeName): IO[PolicyResult]
  def updatePolicy(serviceName: ScopeName, groupName: ScopeName, definition: PolicyDefinition): IO[PolicyResult]
  def deletePolicy(serviceName: ScopeName, groupName: ScopeName): IO[Unit]
