package retryagain.receiver

import cats.effect.{IO, Resource}
import org.http4s.HttpApp

trait ReceiverHttp:
  def app: Resource[IO, HttpApp[IO]]
