package retryagain.executor

import retryagain.common.execution.{ExecutionRepository, ExecutionRepositoryDefault}

trait ExecutorRegistryDefault extends ExecutorRegistry with retryagain.common.database.DatabaseBindings:
  self =>
  lazy val callbackClient: CallbackClient
  override lazy val repository: ExecutionRepository = new ExecutionRepositoryDefault:
    override lazy val database = self.database
  override lazy val executor: RetryExecutor = new CallbackExecutorDefault:
    override lazy val repository = self.repository
    override lazy val client     = self.callbackClient
