package retryagain.executor

import cats.effect.IO
import retryagain.common.WorkerTenants
import retryagain.smithy.api.receiver.ExecutionRequest

final class TenantExecutor(tenants: WorkerTenants, client: CallbackClient) extends RetryExecutor:
  def execute(request: ExecutionRequest): IO[Unit] =
    tenants.route(request.tenantId) { ctx =>
      val registry = new ExecutorRegistryDefault:
        override lazy val dataSource     = tenants.source
        override lazy val tenant         = ctx
        override lazy val callbackClient = client
      registry.executor.execute(request)
    }
