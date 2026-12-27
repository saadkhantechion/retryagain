package retryagain.platform

import cats.effect.IO
import cats.syntax.semigroupk.*
import org.http4s.HttpRoutes
import org.http4s.MediaType
import org.http4s.Method
import org.http4s.Response
import org.http4s.Status

object PlatformVersion:
  def apply(routes: HttpRoutes[IO]): HttpRoutes[IO] =
    HttpRoutes.of[IO] {
      case req
          if (req.method == Method.POST || req.method == Method.PUT) && req.uri.path.renderString.startsWith(
            "/platform/"
          ) =>
        val version = retryagain.smithy.api.tenant.TenantApi.version
        val supported = req.contentType.exists { content =>
          val media = content.mediaType
          media.satisfies(MediaType.application.json) &&
          media.extensions.get("version").contains(version)
        }
        if supported then routes.orNotFound(req)
        else
          IO.pure(
            Response[IO](Status.UnsupportedMediaType)
              .withEntity(s"Expected application/json; version=${version}")
          )
    } <+> routes
