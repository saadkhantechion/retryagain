package retryagain.common

import cats.effect.IO
import retryagain.smithy.api.tenant.*
import java.util.UUID

trait TenantService:
  def createTenant(definition: TenantDefinition): IO[TenantResult]
  def getTenant(id: UUID): IO[TenantResult]
  def resolveActive(subdomain: String): IO[TenantResult]
  def listTenants(): IO[ListTenantsResult]
  def updateTenant(id: UUID, definition: TenantDefinition): IO[TenantResult]
  def deleteTenant(id: UUID): IO[Unit]
  def activateTenant(id: UUID): IO[TenantResult]
  def suspendTenant(id: UUID): IO[TenantResult]
