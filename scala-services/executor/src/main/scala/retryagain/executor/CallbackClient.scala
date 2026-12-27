package retryagain.executor

import cats.effect.IO
import retryagain.common.Delivery
import retryagain.common.DeliveryResult

trait CallbackClient:
  def deliver(delivery: Delivery): IO[DeliveryResult]
