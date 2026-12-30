package retryagain.common.transaction

import scalikejdbc.*

object ResolvedTransactions:
  def settledBefore(cutoff: SQLSyntax): SQLSyntax =
    sqls"""from retry_management r join transactions t using(service,grp,id)
        where t.status='SUCCESS' and r.state='RESOLVED' and r.updated_at <= $cutoff
        and not exists (select 1 from retry_outbox o where o.retry_management_id=r.retry_management_id
                         and o.published_at is null)
        and not exists (select 1 from retry_attempts a where a.retry_management_id=r.retry_management_id
                         and a.completed_at is null)"""
