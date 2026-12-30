package retryagain.executor

import cats.effect.IO
import retryagain.common.execution.{DeliveryOutcome, DeliveryResult, ExecutionRepository}
import retryagain.smithy.api.receiver.ExecutionRequest

import java.net.http.HttpTimeoutException
import java.util.concurrent.TimeoutException

trait CallbackExecutorDefault extends CallbackExecutor:
  lazy val repository: ExecutionRepository
  private def timedOut(error: Throwable): Boolean = error match
    case _: HttpTimeoutException | _: TimeoutException | _: org.apache.kafka.common.errors.TimeoutException => true
    case _ => Option(error.getCause).exists(timedOut)

  def execute(request: ExecutionRequest): IO[Unit] =
    repository.claim(request).flatMap {
      case None => IO.unit
      case Some(delivery) =>
        IO.defer(client.deliver(delivery))
          .handleError {
            case error if timedOut(error) => DeliveryResult(DeliveryOutcome.TIMEOUT)
            case _                        => DeliveryResult(DeliveryOutcome.FAILED)
          }
          .flatMap(repository.complete(delivery, _))
    }
