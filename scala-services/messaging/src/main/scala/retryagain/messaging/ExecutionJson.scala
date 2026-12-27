package retryagain.messaging

import retryagain.smithy.api.receiver.ExecutionRequest
import smithy4s.Blob
import smithy4s.json.Json

object ExecutionJson:
  def key(request: ExecutionRequest): String =
    s"${request.tenantId}/${request.transactionServiceName.value}/${request.transactionGroupName.value}/${request.transactionUUID}"

  def verified(keyBytes: Array[Byte], value: Array[Byte]): Option[ExecutionRequest] =
    Option(value).flatMap(bytes => decode(Blob(bytes)).toOption).filter { request =>
      java.util.Arrays.equals(keyBytes, key(request).getBytes(java.nio.charset.StandardCharsets.UTF_8))
    }

  def encode(request: ExecutionRequest): Blob = Json.writeBlob(request)
  def decode(body: Blob)                      = Json.read[ExecutionRequest](body)
