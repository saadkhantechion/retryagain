package retryagain.messaging

import cats.effect.IO

trait IngressWriter:
  def send(topic: String, key: String, value: Array[Byte], headers: Map[String, String] = Map.empty): IO[Unit]
