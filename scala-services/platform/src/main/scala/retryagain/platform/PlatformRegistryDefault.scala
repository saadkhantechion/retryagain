package retryagain.platform

import cats.syntax.semigroupk.*

import cats.effect.{IO, Resource}
import com.typesafe.config.ConfigFactory
import org.http4s.{Header, HttpRoutes}
import org.typelevel.ci.CIString
import retryagain.common.*
import smithy4s.http4s.SimpleRestJsonBuilder
import javax.sql.DataSource

trait PlatformRegistryDefault extends PlatformRegistry:
  self =>
  lazy val dataSource: DataSource
  lazy val access: AccessControl = AccessControl.console(platform = true)
  lazy val tenantDomain: String  = ConfigFactory.load().getString("retryagain.tenant-domain")
  override lazy val tenantRepository: TenantRepository = new TenantRepositoryDefault:
    override lazy val dataSource = self.dataSource
  override lazy val tenantService: TenantService = new TenantServiceDefault:
    override lazy val repository = self.tenantRepository
  override lazy val tenantApi: retryagain.smithy.api.tenant.TenantApi[IO] = new TenantApiDefault:
    override lazy val service = self.tenantService

  override lazy val routes: Resource[IO, HttpRoutes[IO]] =
    SimpleRestJsonBuilder.routes(tenantApi).resource.map { routes =>
      val api           = PlatformVersion(routes).orNotFound
      val authenticated = access
      val authorization =
        TenantAuthorization.fromRegistry(retryagain.domain.TenantContext.Default, tenantDomain, tenantRepository)
      authenticated.login("/platform/login") <+> HttpRoutes.of[IO] { case request =>
        authenticated
          .authorize(request, "retryagain.platform") { grant =>
            authorization.platform(request, grant)(api(request))
          }
          .map(_.putHeaders(Header.Raw(CIString("Cache-Control"), "no-store")))
      }
    }
