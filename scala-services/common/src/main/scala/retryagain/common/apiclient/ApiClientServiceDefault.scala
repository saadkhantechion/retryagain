package retryagain.common.apiclient

import cats.effect.IO
import retryagain.smithy.api.clients.*

trait ApiClientServiceDefault extends ApiClientService:
  lazy val repository: ApiClientRepository
  private def valid(id: String): Boolean       = id.matches("[a-zA-Z0-9][a-zA-Z0-9_-]{0,63}")
  def list(actor: String): IO[ClientDirectory] = repository.list(actor)
  def register(actor: String, registration: ClientRegistration): IO[ClientResult] =
    val name = registration.transactionServiceName
    if !valid(registration.clientId) || name.isBlank || name.strip != name || name.length > 128 || name.exists(
        _.isControl
      )
    then IO.raiseError(InvalidClient())
    else repository.register(actor, registration)
  def change(actor: String, id: String, change: ClientChange): IO[ClientResult] =
    if !valid(id) || change.revision < 1 then IO.raiseError(InvalidClient())
    else repository.change(actor, id, change)
