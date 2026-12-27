package retryagain.common

import cats.effect.IO
import com.typesafe.config.ConfigFactory
import retryagain.smithy.api.clients.*
import smithy4s.{Blob, Schema}
import smithy4s.json.Json
import java.net.URI
import java.net.http.{HttpClient, HttpRequest, HttpResponse}
import java.time.Duration
import java.util.Base64
import java.nio.charset.StandardCharsets.UTF_8

// Only the local Compose issuer supports provisioning. Never forward an operator JWT.
trait ApiClientRepositoryDefault extends ApiClientRepository:
  lazy val requestTenant: RequestTenant
  private lazy val http   = HttpClient.newBuilder.connectTimeout(Duration.ofSeconds(3)).build()
  private lazy val config = ConfigFactory.load()

  private def call[A: Schema](actor: String, path: String, payload: Option[Blob]): IO[A] =
    requestTenant.current
      .flatMap { tenant =>
        IO.blocking {
          val token = config.getString("retryagain.local-issuer-admin")
          require(token.nonEmpty && config.getString("retryagain.auth.issuer") == "https://demo.invalid")
          val req = HttpRequest
            .newBuilder(URI.create("http://local-issuer:8082/management/api-clients" + path))
            .timeout(Duration.ofSeconds(5))
            .header("Authorization", "Bearer " + token)
            .header("X-Tenant-Id", tenant.tenantId.toString)
            .header("X-Actor", Base64.getUrlEncoder.withoutPadding.encodeToString(actor.getBytes(UTF_8)))
            .header("Content-Type", "application/json; version=1.0")
          payload.foreach { body =>
            req.POST(HttpRequest.BodyPublishers.ofString(body.toUTF8String)); ()
          }
          http.send(req.build(), HttpResponse.BodyHandlers.ofString(UTF_8))
        }
      }
      .adaptError { case _ => ProviderUnavailable() }
      .flatMap { response =>
        response.statusCode match
          case 200 | 201 => IO.fromEither(Json.read[A](Blob(response.body)).left.map(_ => ProviderUnavailable()))
          case 400 if payload.isDefined => IO.raiseError(InvalidClient())
          case 409 if payload.isDefined => IO.raiseError(ClientConflict())
          case 404 if path.nonEmpty     => IO.raiseError(ClientMissing())
          case _                        => IO.raiseError(ProviderUnavailable())
      }
  def list(actor: String): IO[ClientDirectory] = call(actor, "", None)
  def register(actor: String, registration: ClientRegistration): IO[ClientResult] =
    call(actor, "", Some(Json.writeBlob(registration)))
  def change(actor: String, id: String, change: ClientChange): IO[ClientResult] =
    call(actor, "/" + id, Some(Json.writeBlob(change)))
