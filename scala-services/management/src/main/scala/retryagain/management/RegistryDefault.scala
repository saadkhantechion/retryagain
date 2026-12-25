package retryagain.management

import cats.effect.{IO, Resource}
import org.http4s.HttpRoutes
import retryagain.common.*
import retryagain.smithy.api.callback.CallbackApi
import retryagain.smithy.api.policy.PolicyApi
import cats.syntax.semigroupk.*
import java.net.URI
import javax.sql.DataSource
import smithy4s.http4s.SimpleRestJsonBuilder

trait RegistryDefault extends Registry:
  self =>
  lazy val dataSource: DataSource
  lazy val allowedCallbacks: Set[URI]

  override lazy val callbackRepository: CallbackRepository = new CallbackRepositoryDefault:
    override lazy val dataSource = self.dataSource

  override lazy val policyRepository: PolicyRepository = new PolicyRepositoryDefault:
    override lazy val dataSource = self.dataSource

  override lazy val callbackService: CallbackService = new CallbackServiceDefault:
    override lazy val repository = self.callbackRepository
    override lazy val allowedCallbacks = self.allowedCallbacks

  override lazy val policyService: PolicyService = new PolicyServiceDefault:
    override lazy val repository = self.policyRepository
    override lazy val callbacks = self.callbackService

  override lazy val callbackApi: CallbackApi[IO] = new CallbackApiDefault:
    override lazy val service = self.callbackService

  override lazy val policyApi: PolicyApi[IO] = new PolicyApiDefault:
    override lazy val service = self.policyService

  override lazy val routes: Resource[IO, HttpRoutes[IO]] =
    for
      callbacks <- SimpleRestJsonBuilder.routes(callbackApi).resource
      policies <- SimpleRestJsonBuilder.routes(policyApi).resource
    yield ManagementVersion(callbacks <+> policies)
