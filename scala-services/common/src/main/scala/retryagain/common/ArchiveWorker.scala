package retryagain.common

import cats.effect.IO
import scala.concurrent.duration.*

final class ArchiveWorker(tenants: WorkerTenants, repository: ArchiveBatchRepository):
  def poll(limit: Int): IO[Unit] =
    tenants.active.flatMap { contexts =>
      IO.parSequenceN(4)(contexts.map { tenant =>
        repository.tick(tenant, limit).handleErrorWith { error =>
          IO.println(s"Archive poll failed for ${tenant.tenantId}: ${error.getClass.getSimpleName}")
        }
      }).void
    }

  def run(limit: Int, interval: FiniteDuration): IO[Unit] =
    (poll(limit).handleErrorWith(e => IO.println(s"Archive discovery failed: ${e.getClass.getSimpleName}")) *>
      IO.sleep(interval)).foreverM
