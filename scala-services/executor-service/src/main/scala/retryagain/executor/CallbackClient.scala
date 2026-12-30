package retryagain.executor

import cats.effect.IO
import retryagain.common.execution.Delivery
import retryagain.common.execution.DeliveryResult

trait CallbackClient:
  def deliver(delivery: Delivery): IO[DeliveryResult]
