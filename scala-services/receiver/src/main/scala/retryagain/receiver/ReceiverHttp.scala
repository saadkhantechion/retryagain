package retryagain.receiver

import cats.effect.IO
import cats.effect.Resource
import org.http4s.HttpApp

trait ReceiverHttp:
  def app: Resource[IO, HttpApp[IO]]
