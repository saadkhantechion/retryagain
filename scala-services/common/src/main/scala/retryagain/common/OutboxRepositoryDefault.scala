package retryagain.common

import cats.effect.IO
import retryagain.smithy.api.receiver.ExecutionRequest
import retryagain.smithy.api.receiver.ScopeName
import scalikejdbc.*

import java.util.UUID
import retryagain.domain.TenantContext

trait OutboxRepositoryDefault extends OutboxRepository:
  lazy val database: TenantDatabase
  lazy val tenant: TenantContext

  // Reserve one reference per send. A failed or interrupted send becomes visible again after the lease.
  def reserve: IO[Option[Publication]] = database.localTx(tenant) { implicit session =>
    sql"""with candidate as (
          select o.execution_id,r.id,r.service,r.grp,r.policy_version,p.policy_uuid
          from retry_outbox o
          join retry_management r on r.retry_management_id=o.retry_management_id and r.revision=o.revision
          join policies p on p.policy_id=r.policy_id
          join transactions t on (t.service,t.grp,t.id)=(r.service,r.grp,r.id)
          where o.published_at is null and o.available_at <= now()
            and not p.paused and r.state='QUEUED' and t.status='FAILED' and (r.expires_at is null or r.expires_at>now())
          order by o.created_at,o.execution_id limit 1 for update of o skip locked
        )
        update retry_outbox o set publication_token=gen_random_uuid(),available_at=now()+interval '30 seconds'
        from candidate c where c.execution_id=o.execution_id
        returning o.execution_id,o.publication_token,o.revision,c.id,c.service,c.grp,c.policy_version,c.policy_uuid"""
      .map { row =>
        Publication(
          UUID.fromString(row.string("publication_token")),
          ExecutionRequest(
            tenantId = tenant.tenantId,
            executionUUID = UUID.fromString(row.string("execution_id")),
            transactionUUID = UUID.fromString(row.string("id")),
            transactionServiceName = ScopeName(row.string("service")),
            transactionGroupName = ScopeName(row.string("grp")),
            retryPolicyUUID = UUID.fromString(row.string("policy_uuid")),
            retryPolicyVersion = row.int("policy_version"),
            recordVersion = row.long("revision")
          )
        )
      }
      .single
      .apply()
  }

  def acknowledge(publication: Publication): IO[Boolean] =
    if publication.request.tenantId != tenant.tenantId then IO.pure(false)
    else
      database.localTx(tenant) { implicit session =>
        sql"""update retry_outbox set published_at=now(),publication_token=null
          where execution_id=cast(${publication.request.executionUUID.toString} as uuid)
            and publication_token=cast(${publication.token.toString} as uuid) and published_at is null""".update
          .apply() == 1
      }
