package retryagain.management

import cats.effect.IO
import cats.syntax.semigroupk.*
import org.http4s.HttpRoutes
import org.http4s.MediaType
import org.http4s.Method
import org.http4s.Response
import org.http4s.Status
import retryagain.smithy.api.callback.CallbackApi
import retryagain.smithy.api.policy.PolicyApi
import retryagain.smithy.api.scheduler.SchedulerApi

object ManagementVersion:
  def apply(routes: HttpRoutes[IO]): HttpRoutes[IO] =
    HttpRoutes.of[IO] {
      case req
          if (req.method == Method.POST || req.method == Method.PUT) && req.uri.path.renderString.startsWith(
            "/management/"
          ) =>
        val version =
          if req.uri.path.renderString.startsWith("/management/callbacks") then CallbackApi.version
          else if req.uri.path.renderString.startsWith("/management/schedulers") then SchedulerApi.version
          else if req.uri.path.renderString.startsWith("/management/recovery/") then
            retryagain.smithy.api.recovery.RecoveryApi.version
          else if req.uri.path.renderString.startsWith("/management/archives") then
            retryagain.smithy.api.archive.ArchiveApi.version
          else if req.uri.path.renderString.startsWith("/management/alerts") then
            retryagain.smithy.api.alert.AlertApi.version
          else PolicyApi.version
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
