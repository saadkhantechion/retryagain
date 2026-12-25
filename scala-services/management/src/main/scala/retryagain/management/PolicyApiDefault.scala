package retryagain.management

import cats.effect.IO
import retryagain.api.ScopeName
import retryagain.smithy.api.policy.*
import retryagain.common.PolicyService

trait PolicyApiDefault extends PolicyApi[IO]:
  lazy val service: PolicyService

  def createPolicy(definition: PolicyDefinition): IO[PolicyResult] =
    service.createPolicy(definition)

  def getPolicy(serviceName: ScopeName, groupName: ScopeName): IO[PolicyResult] =
    service.getPolicy(serviceName, groupName)

  def updatePolicy(serviceName: ScopeName, groupName: ScopeName, definition: PolicyDefinition): IO[PolicyResult] =
    service.updatePolicy(serviceName, groupName, definition)

  def deletePolicy(serviceName: ScopeName, groupName: ScopeName): IO[Unit] =
    service.deletePolicy(serviceName, groupName)
