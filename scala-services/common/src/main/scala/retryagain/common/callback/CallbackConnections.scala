package retryagain.common.callback

import cats.effect.IO
import retryagain.smithy.api.callback.*

trait CallbackConnections:
  def credentials: IO[List[CallbackCredential]]
  def test(endpoint: CallbackEndpoint): IO[TestCallbackConnectionOutput]
