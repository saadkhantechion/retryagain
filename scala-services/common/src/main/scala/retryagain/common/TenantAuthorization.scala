package retryagain.common

import cats.effect.IO
import com.typesafe.config.ConfigFactory
import org.http4s.{Request, Response, Status}
import org.typelevel.ci.CIString
import retryagain.domain.TenantContext
import retryagain.smithy.api.tenant.TenantStatus
import java.util.Locale

/** A deployment either fixes one UUID or requires one DNS label under the configured base domain. */
final class TenantAuthorization(
    fixed: TenantContext,
    domain: String,
    activeLabel: TenantContext => IO[Option[String]]
):
  private val base = TenantAuthorization.checkedDomain(domain)

  private def hostMatches(request: Request[IO], subdomain: String): Boolean =
    if base.isEmpty then true
    else
      val expected = subdomain + "." + base
      request.headers.headers.filter(_.name == CIString("Host")) match
        case List(host) =>
          val authority = host.value.toLowerCase(Locale.ROOT)
          val parts     = authority.split(":", -1)
          val validPort = parts.length == 1 || (parts.length == 2 && parts(1).matches("[0-9]{1,5}") &&
            parts(1).toInt >= 1 && parts(1).toInt <= 65535)
          expected.length <= 253 && parts.head == expected && validPort &&
          request.uri.authority.forall(_.renderString.equalsIgnoreCase(authority))
        case _ => false

  private def forbidden = IO.pure(Response[IO](Status.Forbidden))

  def platform(request: Request[IO], grant: AccessGrant)(run: => IO[Response[IO]]): IO[Response[IO]] =
    if grant.tenantId.isEmpty && hostMatches(request, "admin") then run else forbidden

  def business(request: Request[IO], grant: AccessGrant, scope: RequestTenant)(
      run: => IO[Response[IO]]
  ): IO[Response[IO]] =
    grant.tenantId match
      case Some(id) if base.nonEmpty || id == fixed.tenantId =>
        val tenant = TenantContext(id)
        activeLabel(tenant).attempt.flatMap {
          case Right(Some(name)) if hostMatches(request, name) => scope.use(tenant)(IO.defer(run))
          case Left(_)                                         => IO.pure(Response[IO](Status.ServiceUnavailable))
          case _                                               => forbidden
        }
      case _ => forbidden

object TenantAuthorization:
  private[common] def checkedDomain(domain: String): String =
    val base  = domain.toLowerCase(Locale.ROOT)
    val label = "[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?"
    require(
      base.isEmpty || (base.length <= 251 && base.split("\\.", -1).forall(_.matches(label))),
      "Invalid tenant base domain"
    )
    base

  def configured(fixed: TenantContext, repository: TenantRepository): TenantAuthorization =
    fromRegistry(fixed, ConfigFactory.load().getString("retryagain.tenant-domain"), repository)

  def fromRegistry(fixed: TenantContext, domain: String, repository: TenantRepository): TenantAuthorization =
    new TenantAuthorization(
      fixed,
      domain,
      ctx => repository.find(ctx.tenantId).map(_.filter(_.status == TenantStatus.ACTIVE).map(_.subdomain))
    )
