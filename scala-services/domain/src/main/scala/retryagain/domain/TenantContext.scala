package retryagain.domain

import java.util.UUID

/** A caller cannot supply an arbitrary PostgreSQL identifier. */
final case class TenantContext(tenantId: UUID):
  val schemaName: String = "tenant_" + tenantId.toString.replace("-", "")

object TenantContext:
  val Default: TenantContext = TenantContext(new UUID(0L, 1L))
