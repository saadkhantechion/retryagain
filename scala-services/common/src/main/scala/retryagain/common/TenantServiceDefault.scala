package retryagain.common

import cats.effect.IO
import retryagain.smithy.api.receiver.StorageFailure
import retryagain.smithy.api.tenant.*
import java.sql.SQLException
import java.util.{Locale, UUID}

trait TenantServiceDefault extends TenantService:
  lazy val repository: TenantRepository

  private val reserved = Set("www", "admin", "app", "api", "auth", "docs")

  private def normalized(input: TenantDefinition): IO[TenantDefinition] =
    val name  = input.tenantName.strip()
    val label = input.subdomain.toLowerCase(Locale.ROOT)
    if name.isBlank || name.length > 160 || name.exists(_.isControl) || reserved(label) ||
      !label.matches("[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?")
    then IO.raiseError(InvalidTenant())
    else IO.pure(TenantDefinition(name, label))

  private def storage[A](op: IO[A]): IO[A] = op.adaptError {
    case e: TenantConflict                           => e
    case e: TenantNotFound                           => e
    case e: SQLException if e.getSQLState == "23505" => TenantConflict()
    case _                                           => StorageFailure()
  }

  def createTenant(definition: TenantDefinition): IO[TenantResult] =
    normalized(definition).flatMap(d => storage(repository.create(d)))
  def getTenant(id: UUID): IO[TenantResult] =
    storage(repository.details(id)).flatMap(IO.fromOption(_)(TenantNotFound()))
  def resolveActive(subdomain: String): IO[TenantResult] =
    storage(repository.findBySubdomain(subdomain.toLowerCase(Locale.ROOT)))
      .flatMap(row => IO.fromOption(row.filter(_.status == TenantStatus.ACTIVE))(TenantNotFound()))
  def listTenants(): IO[ListTenantsResult] = storage(repository.list()).map(ListTenantsResult(_))
  def updateTenant(id: UUID, definition: TenantDefinition): IO[TenantResult] =
    normalized(definition).flatMap(d => storage(repository.update(id, d))).flatMap(IO.fromOption(_)(TenantNotFound()))
  def deleteTenant(id: UUID): IO[Unit]           = storage(repository.deletePending(id))
  def activateTenant(id: UUID): IO[TenantResult] = storage(repository.setStatus(id, TenantStatus.ACTIVE))
  def suspendTenant(id: UUID): IO[TenantResult]  = storage(repository.setStatus(id, TenantStatus.SUSPENDED))
