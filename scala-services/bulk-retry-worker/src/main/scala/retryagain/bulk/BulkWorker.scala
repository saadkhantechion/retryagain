package retryagain.bulk

import cats.effect.IO

final case class BulkRecord(
    topic: String,
    partition: Int,
    offset: Long,
    key: String,
    value: Array[Byte],
    headers: Map[String, String]
):
  def source: String = s"$topic:$partition:$offset"

trait BulkWorker:
  def consume(record: BulkRecord): IO[Unit]
  def publishBatch: IO[Boolean]
  def publishLetter: IO[Boolean]
