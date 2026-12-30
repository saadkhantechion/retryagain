package retryagain.executor

import retryagain.common.execution.ExecutionRepository

trait ExecutorRegistry:
  lazy val repository: ExecutionRepository
  lazy val executor: RetryExecutor
