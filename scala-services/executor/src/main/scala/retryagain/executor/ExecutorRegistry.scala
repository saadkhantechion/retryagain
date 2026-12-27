package retryagain.executor

import retryagain.common.ExecutionRepository

trait ExecutorRegistry:
  lazy val repository: ExecutionRepository
  lazy val executor: RetryExecutor
