package retryagain.bulk

import retryagain.common.BulkWorkRepository

trait BulkRetryRegistry:
  lazy val repository: BulkWorkRepository
  lazy val worker: BulkWorker
