package retryagain.common.alert

import cats.effect.IO
import java.time.Instant
import scala.concurrent.duration.*

final class AlertWorker(repository: AlertRepository, send: AlertDispatch => IO[Boolean]):
  def dispatchOne(now: Instant): IO[Boolean] =
    repository.claim(now).flatMap {
      case None => IO.pure(false)
      case Some(dispatch) =>
        IO.defer(send(dispatch))
          .handleError(_ => false)
          .flatMap(ok => repository.finish(dispatch.event, ok, now))
          .as(true)
    }

  private def logFailure(e: Throwable): IO[Unit] = IO.println(s"Alert worker failed: ${e.getClass.getSimpleName}")
  def evaluate(interval: FiniteDuration): IO[Unit] =
    (IO.realTimeInstant.flatMap(repository.evaluate).handleErrorWith(logFailure) *> IO.sleep(interval)).foreverM
  def deliver: IO[Unit] =
    IO.realTimeInstant
      .flatMap(dispatchOne)
      .handleErrorWith(e => logFailure(e).as(false))
      .flatMap(found => if found then IO.cede else IO.sleep(1.second))
      .foreverM
