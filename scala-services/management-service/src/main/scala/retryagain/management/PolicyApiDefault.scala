package retryagain.management

import cats.effect.IO
import retryagain.common.policy.PolicyService
import retryagain.smithy.api.policy.*
import retryagain.smithy.api.receiver.ScopeName

trait PolicyApiDefault extends PolicyApi[IO]:
  lazy val service: PolicyService

  def createPolicy(definition: PolicyDefinition): IO[PolicyResult] =
    service.createPolicy(definition)

  def getPolicy(serviceName: ScopeName, groupName: ScopeName): IO[PolicyResult] =
    service.getPolicy(serviceName, groupName)

  def listPolicies(): IO[ListPoliciesResult] =
    service.listPolicies().map(ListPoliciesResult(_))

  def updatePolicy(serviceName: ScopeName, groupName: ScopeName, definition: PolicyDefinition): IO[PolicyResult] =
    service.updatePolicy(serviceName, groupName, definition)

  def deletePolicy(serviceName: ScopeName, groupName: ScopeName): IO[Unit] =
    service.deletePolicy(serviceName, groupName)
