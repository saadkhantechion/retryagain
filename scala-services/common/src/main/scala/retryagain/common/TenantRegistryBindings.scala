package retryagain.common

import com.typesafe.config.ConfigFactory
import retryagain.domain.TenantContext
import java.util.UUID
import javax.sql.DataSource

/** One immutable tenant binding per registry. Different bindings may share a pool. */
trait TenantRegistryBindings:
  self =>
  lazy val dataSource: DataSource
  lazy val tenant: TenantContext =
    TenantContext(UUID.fromString(ConfigFactory.load().getString("retryagain.tenant-id")))
  lazy val database: TenantDatabase = new TenantDatabaseDefault:
    override lazy val dataSource = self.dataSource
