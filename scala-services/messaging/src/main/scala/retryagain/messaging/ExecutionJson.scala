package retryagain.messaging

import retryagain.api.ExecutionRequest
import smithy4s.Blob
import smithy4s.json.Json

object ExecutionJson:
  def encode(request: ExecutionRequest): Blob = Json.writeBlob(request)
  def decode(body: Blob)                      = Json.read[ExecutionRequest](body)
