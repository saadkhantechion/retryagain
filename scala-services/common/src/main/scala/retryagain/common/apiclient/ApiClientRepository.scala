package retryagain.common.apiclient

import cats.effect.IO
import retryagain.smithy.api.clients.*

trait ApiClientRepository:
  def list(actor: String): IO[ClientDirectory]
  def register(actor: String, registration: ClientRegistration): IO[ClientResult]
  def change(actor: String, id: String, change: ClientChange): IO[ClientResult]
