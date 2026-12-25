package retryagain.management

import cats.effect.IO
import cats.effect.Resource
import org.http4s.HttpRoutes
import retryagain.common.*
import retryagain.smithy.api.callback.CallbackApi
import retryagain.smithy.api.policy.PolicyApi

trait ManagementRegistry:
  lazy val callbackRepository: CallbackRepository
  lazy val policyRepository: PolicyRepository
  lazy val callbackService: CallbackService
  lazy val policyService: PolicyService
  lazy val callbackApi: CallbackApi[IO]
  lazy val policyApi: PolicyApi[IO]
  lazy val routes: Resource[IO, HttpRoutes[IO]]
