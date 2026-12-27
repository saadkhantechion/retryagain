package retryagain.common

import cats.effect.IO
import retryagain.smithy.api.tenant.*
import scalikejdbc.*
import smithy4s.time.Timestamp
import java.util.UUID
import retryagain.domain.TenantContext
import javax.sql.DataSource

trait TenantRepositoryDefault extends TenantRepository:
  lazy val dataSource: DataSource

  private def tenant(row: WrappedResultSet): TenantResult =
    TenantResult(
      UUID.fromString(row.string("tenant_id")),
      row.string("tenant_name"),
      row.string("subdomain"),
      row.string("schema_name"),
      TenantStatus.fromString(row.string("status")).get,
      Timestamp.fromInstant(row.timestamp("created_at").toInstant)
    )

  def create(definition: TenantDefinition): IO[TenantResult] = IO.blocking {
    DB(dataSource.getConnection).localTx { implicit session =>
      sql"""insert into platform.tenants(tenant_name,subdomain)
             values (${definition.tenantName},${definition.subdomain}) returning *""".map(tenant).single.apply().get
    }
  }

  private def provisioned(id: UUID)(using DBSession): Boolean =
    val history = TenantContext(id).schemaName + ".flyway_schema_history"
    val exists  = sql"select to_regclass($history) is not null".map(_.boolean(1)).single.apply().contains(true)
    exists && {
      // Only the UUID-derived schema name enters the SQL identifier.
      val table = SQLSyntax.createUnsafely(history)
      sql"""select success from $table where version is not null
            order by installed_rank desc limit 1""".map(_.boolean(1)).single.apply().contains(true)
    }

  def details(id: UUID): IO[Option[TenantResult]] = IO.blocking {
    DB(dataSource.getConnection).readOnly { implicit session =>
      sql"select * from platform.tenants where tenant_id=cast(${id.toString} as uuid)"
        .map(tenant)
        .single
        .apply()
        .map(row => row.copy(provisioned = Some(provisioned(id))))
    }
  }

  def find(id: UUID): IO[Option[TenantResult]] = IO.blocking {
    DB(dataSource.getConnection).readOnly { implicit session =>
      sql"select * from platform.tenants where tenant_id=cast(${id.toString} as uuid)".map(tenant).single.apply()
    }
  }

  def findBySubdomain(subdomain: String): IO[Option[TenantResult]] = IO.blocking {
    DB(dataSource.getConnection).readOnly { implicit session =>
      sql"select * from platform.tenants where subdomain=$subdomain".map(tenant).single.apply()
    }
  }

  def list(): IO[List[TenantResult]] = IO.blocking {
    DB(dataSource.getConnection).readOnly { implicit session =>
      sql"select * from platform.tenants order by subdomain".map(tenant).list.apply()
    }
  }

  def update(id: UUID, definition: TenantDefinition): IO[Option[TenantResult]] = IO.blocking {
    DB(dataSource.getConnection).localTx { implicit session =>
      sql"""update platform.tenants set tenant_name=${definition.tenantName}, subdomain=${definition.subdomain}
             where tenant_id=cast(${id.toString} as uuid) returning *""".map(tenant).single.apply()
    }
  }

  private def locked(id: UUID)(using DBSession): TenantResult =
    sql"select * from platform.tenants where tenant_id=cast(${id.toString} as uuid) for update"
      .map(tenant)
      .single
      .apply()
      .getOrElse(throw TenantNotFound())

  def deletePending(id: UUID): IO[Unit] = IO.blocking {
    DB(dataSource.getConnection).localTx { implicit session =>
      if locked(id).status != TenantStatus.PENDING then throw TenantConflict()
      if id == TenantContext.Default.tenantId then throw TenantConflict()
      sql"delete from platform.tenants where tenant_id=cast(${id.toString} as uuid)".update.apply()
      ()
    }
  }

  def setStatus(id: UUID, status: TenantStatus): IO[TenantResult] = IO.blocking {
    DB(dataSource.getConnection).localTx { implicit session =>
      val current = locked(id)
      if status == TenantStatus.PENDING || (status == TenantStatus.SUSPENDED && current.status == TenantStatus.PENDING)
      then throw TenantConflict()
      if status == TenantStatus.ACTIVE then
        val schema = TenantContext(id).schemaName
        if !provisioned(id) then throw TenantConflict()
        // Consumers advance past suspended tenants. Re-arm current queued references on resume,
        // invalidating any outstanding publication token so a late acknowledgement cannot hide them.
        if current.status == TenantStatus.SUSPENDED then
          val outbox  = SQLSyntax.createUnsafely(schema + ".retry_outbox")
          val retries = SQLSyntax.createUnsafely(schema + ".retry_management")
          sql"""update $outbox o set published_at=null,publication_token=null,available_at=now()
                from $retries r where o.retry_management_id=r.retry_management_id
                and o.revision=r.revision and r.state='QUEUED'""".update.apply()
          ()
      sql"""update platform.tenants set status=${status.stringValue} where tenant_id=cast(${id.toString} as uuid)
           returning *""".map(tenant).single.apply().get
    }
  }
