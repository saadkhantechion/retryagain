package retryagain.platform

import cats.effect.{IO, Resource}
import org.http4s.HttpRoutes
import retryagain.common.{TenantRepository, TenantService}
import retryagain.smithy.api.tenant.TenantApi

trait PlatformRegistry:
  lazy val tenantRepository: TenantRepository
  lazy val tenantService: TenantService
  lazy val tenantApi: TenantApi[IO]
  lazy val routes: Resource[IO, HttpRoutes[IO]]
