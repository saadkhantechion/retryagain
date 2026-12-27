package retryagain.common

import cats.effect.IO
import com.typesafe.config.ConfigFactory
import retryagain.domain.TenantContext
import retryagain.smithy.api.tenant.TenantStatus
import java.util.UUID
import javax.sql.DataSource

/** Refresh membership on every sweep. A dedicated deployment stays pinned to one UUID. */
final class WorkerTenants(val source: DataSource, fixed: Option[TenantContext]):
  def shared: Boolean = fixed.isEmpty

  private val registry = new TenantRepositoryDefault:
    override lazy val dataSource = source

  def active: IO[List[TenantContext]] =
    val rows = fixed match
      case Some(ctx) => registry.find(ctx.tenantId).map(_.toList)
      case None      => registry.list()
    rows.map(_.filter(_.status == TenantStatus.ACTIVE).map(row => TenantContext(row.tenantId)))

  def route(id: UUID)(run: TenantContext => IO[Unit]): IO[Unit] =
    val ctx = TenantContext(id)
    if fixed.exists(_ != ctx) then IO.unit
    else
      run(ctx).recoverWith { case error: TenantUnavailable =>
        // If reactivation raced the claim, retry instead of committing a potentially lost message.
        registry.find(id).flatMap {
          case Some(row) if row.status == TenantStatus.ACTIVE => IO.raiseError(error)
          case _                                              => IO.unit
        }
      }

object WorkerTenants:
  def configured(source: DataSource): WorkerTenants =
    val config = ConfigFactory.load().getConfig("retryagain")
    val fixed = Option.when(TenantAuthorization.checkedDomain(config.getString("tenant-domain")).isEmpty)(
      TenantContext(UUID.fromString(config.getString("tenant-id")))
    )
    new WorkerTenants(source, fixed)
