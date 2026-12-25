package retryagain.receiver

import cats.data.Kleisli
import cats.effect.IO
import cats.effect.IOLocal
import cats.effect.Resource
import org.http4s.Header
import org.http4s.HttpApp
import org.http4s.MediaType
import org.http4s.Response
import org.http4s.Status
import org.http4s.headers.Accept
import org.http4s.headers.`Content-Type`
import org.typelevel.ci.CIString
import retryagain.api.*
import retryagain.contracts.OriginalJson
import smithy4s.Blob
import smithy4s.Document
import smithy4s.http4s.SimpleRestJsonBuilder
import smithy4s.json.Json

import java.nio.charset.StandardCharsets.UTF_8

trait ReceiverHttpDefault extends ReceiverHttp:
  lazy val service: ReceiverService[IO]
  lazy val requestBody: IOLocal[Option[OriginalJson]]
  private val maxBytes = 1024 * 1024

  // Smithy clients explicitly request JSON. Preserve v1 text responses by default.
  private def asText(response: Response[IO]): IO[Response[IO]] =
    if response.status == Status.BadRequest then
      IO.pure(Response[IO](Status.BadRequest).withEntity(InvalidMessage().body))
    else if response.contentType.exists(_.mediaType == MediaType.application.json) then
      response.body.compile.to(Array).map { bytes =>
        Json.readDocument(Blob(bytes)) match
          case Right(Document.DString(value)) => response.withEntity(value)
          case _                              => response.withBodyStream(fs2.Stream.emits(bytes))
      }
    else IO.pure(response)

  def app: Resource[IO, HttpApp[IO]] =
    SimpleRestJsonBuilder.routes(service).resource.map { routes =>
      val run = routes.orNotFound
      Kleisli { request =>
        val json = request.headers
          .get[Accept]
          .exists(_.values.exists(r => r.mediaRange == MediaType.application.json && r.qValue.isAcceptable))
        // Retain sender extensions for JSONB equality while Smithy4s decodes the typed input.
        request.body.take(maxBytes + 1L).compile.to(Array).flatMap { bytes =>
          if bytes.length > maxBytes then
            val response = Response[IO](Status.PayloadTooLarge)
            val body     = TooLarge().body
            if json then
              IO.pure(
                response
                  .withEntity(Json.writeDocumentAsBlob(Document.fromString(body)).toUTF8String)
                  .putHeaders(
                    `Content-Type`(MediaType.application.json),
                    Header.Raw(CIString("X-Error-Type"), TooLarge.id.name)
                  )
              )
            else IO.pure(response.withEntity(body))
          else
            val original = OriginalJson(new String(bytes, UTF_8))
            requestBody.get
              .bracket { _ =>
                requestBody.set(Some(original)) *> run(request.withBodyStream(fs2.Stream.emits(bytes)))
              }(requestBody.set)
              .flatMap { response =>
                if json then IO.pure(response) else asText(response)
              }
        }
      }
    }
