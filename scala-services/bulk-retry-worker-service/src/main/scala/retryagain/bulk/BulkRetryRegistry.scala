package retryagain.bulk

import retryagain.common.bulk.BulkWorkRepository

trait BulkRetryRegistry:
  lazy val repository: BulkWorkRepository
  lazy val worker: BulkWorker
