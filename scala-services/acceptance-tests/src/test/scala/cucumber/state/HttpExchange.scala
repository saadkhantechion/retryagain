package cucumber.state

import cats.effect.IO
import org.http4s.Header
import org.http4s.HttpApp
import org.http4s.Method
import org.http4s.Request
import org.http4s.Uri
import org.typelevel.ci.CIString

final class HttpExchange:
  object request:
    var method  = ""
    var url     = ""
    var headers = Map.empty[String, String]
    var payload = ""

  object response:
    var status  = 0
    var headers = Map.empty[String, List[String]]
    var body    = ""

  def invoke(app: HttpApp[IO]): IO[Unit] =
    val base = Request[IO](
      method = Method.fromString(request.method).fold(throw _, identity),
      uri = Uri.unsafeFromString(request.url)
    )
    val req = if request.payload.isEmpty then base else base.withEntity(request.payload)
    val httpRequest = request.headers.foldLeft(req) { case (current, (name, value)) =>
      current.putHeaders(Header.Raw(CIString(name), value))
    }
    app(httpRequest).flatMap { result =>
      result.as[String].map { body =>
        response.status = result.status.code
        response.headers = result.headers.headers.groupMap(_.name.toString)(_.value)
        response.body = body
      }
    }
