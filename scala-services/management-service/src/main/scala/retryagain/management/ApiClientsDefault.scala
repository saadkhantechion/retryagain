package retryagain.management

import cats.effect.{IO, IOLocal}
import retryagain.common.apiclient.ApiClientService
import retryagain.smithy.api.clients.*

trait ApiClientsDefault extends ApiClients[IO]:
  lazy val service: ApiClientService
  lazy val subject: IOLocal[Option[String]]
  private def actor                         = subject.get.flatMap(IO.fromOption(_)(ProviderUnavailable()))
  def listApiClients(): IO[ClientDirectory] = actor.flatMap(service.list)
  def registerApiClient(registration: ClientRegistration): IO[ClientResult] =
    actor.flatMap(service.register(_, registration))
  def changeApiClient(clientId: String, change: ClientChange): IO[ClientResult] =
    actor.flatMap(service.change(_, clientId, change))
