package retryagain.common

import cats.effect.IO
import retryagain.domain.TenantContext

trait ArchiveBatchRepository:
  def tick(tenant: TenantContext, limit: Int): IO[Unit]
