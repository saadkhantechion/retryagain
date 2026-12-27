package retryagain.migrator

import org.flywaydb.core.Flyway
import retryagain.domain.TenantContext
import scalikejdbc.*
import java.util.UUID
import javax.sql.DataSource
import scala.util.Try

trait FlywayMigrator extends DatabaseMigrator:
  lazy val source: DataSource

  private def flyway(schema: String, location: String): Flyway =
    Flyway
      .configure()
      .dataSource(source)
      .defaultSchema(schema)
      .schemas(schema)
      .locations("classpath:db/" + location)
      .cleanDisabled(true)
      .load()

  def migrateTenant(tenant: TenantContext): Unit =
    val registered = DB(source.getConnection).readOnly { implicit session =>
      sql"""select 1 from platform.tenants where tenant_id=cast(${tenant.tenantId.toString} as uuid)
             and schema_name=${tenant.schemaName}""".map(_.int(1)).single.apply()
    }
    require(registered.isDefined, "Unknown tenant")
    flyway(tenant.schemaName, "migration").migrate()
    ()

  def migrate(): Unit =
    flyway("platform", "platform").migrate()
    val defaultId = TenantContext.Default.tenantId.toString
    val tenants = DB(source.getConnection).localTx { implicit session =>
      sql"""insert into platform.tenants(tenant_id,tenant_name,subdomain)
          values (cast($defaultId as uuid),'Default','default') on conflict (tenant_id) do nothing""".update.apply()
      sql"select tenant_id from platform.tenants order by tenant_id"
        .map(row => TenantContext(UUID.fromString(row.string(1))))
        .list
        .apply()
    }
    DB(source.getConnection).readOnly { implicit session =>
      if sql"select to_regclass('public.transactions') is not null".map(_.boolean(1)).single.apply().contains(true)
      then System.err.println("Legacy public tables remain untouched. Tenant schemas do not include legacy records.")
    }
    val failures = tenants.flatMap { tenant =>
      Try {
        migrateTenant(tenant)
        if tenant == TenantContext.Default then
          DB(source.getConnection).localTx { implicit session =>
            sql"""update platform.tenants set status='ACTIVE'
                  where tenant_id=cast($defaultId as uuid) and status='PENDING'""".update.apply()
          }
      }.failed.toOption.map(error => new IllegalStateException(s"Migration failed for ${tenant.tenantId}", error))
    }
    if failures.nonEmpty then
      val error = new IllegalStateException(s"${failures.size} tenant migrations failed")
      failures.foreach(error.addSuppressed)
      throw error
