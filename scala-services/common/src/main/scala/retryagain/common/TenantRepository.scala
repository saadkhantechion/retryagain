package retryagain.common

import cats.effect.IO
import retryagain.smithy.api.tenant.*
import java.util.UUID

trait TenantRepository:
  def create(definition: TenantDefinition): IO[TenantResult]
  def details(id: UUID): IO[Option[TenantResult]]
  def find(id: UUID): IO[Option[TenantResult]]
  def findBySubdomain(subdomain: String): IO[Option[TenantResult]]
  def list(): IO[List[TenantResult]]
  def update(id: UUID, definition: TenantDefinition): IO[Option[TenantResult]]
  def deletePending(id: UUID): IO[Unit]
  def setStatus(id: UUID, status: TenantStatus): IO[TenantResult]
