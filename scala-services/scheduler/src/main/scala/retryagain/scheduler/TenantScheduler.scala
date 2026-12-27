package retryagain.scheduler

import cats.effect.IO
import retryagain.common.WorkerTenants
import retryagain.messaging.ExecutionPublisher
import java.time.Instant

final class TenantScheduler(tenants: WorkerTenants):
  // One bounded batch per tenant per pass. A broken schema cannot block other tenants.
  private def sweep(operation: String)(work: SchedulerRegistryDefault => IO[Int]): IO[Int] =
    tenants.active.flatMap { contexts =>
      IO.parSequenceN(4)(contexts.map { ctx =>
        val registry = new SchedulerRegistryDefault:
          override lazy val dataSource = tenants.source
          override lazy val tenant     = ctx
        work(registry).handleErrorWith { error =>
          IO.println(s"$operation failed: ${ctx.tenantId} ${error.getClass.getSimpleName}").as(0)
        }
      }).map(_.sum)
    }

  def poll(now: Instant, limit: Int): IO[Int] = sweep("Poll")(_.scheduler.poll(now, limit))
  def publish(client: ExecutionPublisher): IO[Int] =
    sweep("Publication")(_.relay(client).publishNext.map(sent => if sent then 1 else 0))
  def redact(before: Instant, limit: Int): IO[Int] =
    sweep("Retention")(_.retention.redactResolved(before, limit))
