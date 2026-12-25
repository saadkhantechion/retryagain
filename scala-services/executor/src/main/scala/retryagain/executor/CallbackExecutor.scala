package retryagain.executor

trait CallbackExecutor extends RetryExecutor:
  protected lazy val client: CallbackClient
