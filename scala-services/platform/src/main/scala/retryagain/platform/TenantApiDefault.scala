package retryagain.platform

import cats.effect.IO
import java.util.UUID
import retryagain.common.TenantService
import retryagain.smithy.api.tenant.*

trait TenantApiDefault extends TenantApi[IO]:
  lazy val service: TenantService
  def createTenant(definition: TenantDefinition): IO[TenantResult]           = service.createTenant(definition)
  def getTenant(id: UUID): IO[TenantResult]                                  = service.getTenant(id)
  def listTenants(): IO[ListTenantsResult]                                   = service.listTenants()
  def updateTenant(id: UUID, definition: TenantDefinition): IO[TenantResult] = service.updateTenant(id, definition)
  def deleteTenant(id: UUID): IO[Unit]                                       = service.deleteTenant(id)
  def activateTenant(id: UUID): IO[TenantResult]                             = service.activateTenant(id)
  def suspendTenant(id: UUID): IO[TenantResult]                              = service.suspendTenant(id)
