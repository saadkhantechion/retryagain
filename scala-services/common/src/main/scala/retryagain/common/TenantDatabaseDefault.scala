package retryagain.common

import cats.effect.IO
import retryagain.domain.TenantContext
import scalikejdbc.*
import javax.sql.DataSource

trait TenantDatabaseDefault extends TenantDatabase:
  lazy val dataSource: DataSource

  private def run[A](tenant: TenantContext, mode: Option[SQLSyntax])(operation: DBSession => A): IO[A] =
    IO.blocking {
      DB(dataSource.getConnection).localTx { implicit session =>
        mode.foreach { statement =>
          sql"$statement".execute.apply(); ()
        }
        // Only a registered, active schema can be selected. No public fallback.
        // pg_catalog remains implicitly first. Explicit pg_temp prevents temporary table shadowing.
        val selected = sql"""select pg_catalog.set_config('search_path', t.schema_name || ', pg_temp', true)
            from platform.tenants t join pg_catalog.pg_namespace n on n.nspname=t.schema_name
            where t.tenant_id=cast(${tenant.tenantId.toString} as uuid) and t.status='ACTIVE'
              and t.schema_name=${tenant.schemaName} and pg_catalog.has_schema_privilege(n.oid,'USAGE')"""
          .map(_.string(1))
          .single
          .apply()
        if selected.isEmpty then throw TenantUnavailable(tenant)
        operation(session)
      }
    }

  def localTx[A](tenant: TenantContext)(operation: DBSession => A): IO[A] = run(tenant, None)(operation)
  def readOnly[A](tenant: TenantContext)(operation: DBSession => A): IO[A] =
    run(tenant, Some(sqls"set transaction read only"))(operation)
  def snapshot[A](tenant: TenantContext)(operation: DBSession => A): IO[A] =
    run(tenant, Some(sqls"set transaction isolation level repeatable read, read only"))(operation)
