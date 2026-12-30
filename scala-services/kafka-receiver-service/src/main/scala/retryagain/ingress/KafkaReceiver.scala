package retryagain.ingress

import cats.effect.IO

final case class IngressRecord(topic: String, partition: Int, offset: Long, key: Array[Byte], value: Array[Byte]):
  override def toString: String = s"$topic:$partition:$offset"

trait KafkaReceiver:
  def process(record: IngressRecord, commit: IO[Unit]): IO[Unit]
