package retryagain.bulk

import cats.effect.{IO, IOApp}
import cats.syntax.all.*
import com.typesafe.config.ConfigFactory
import fs2.kafka.{AutoOffsetReset, ConsumerSettings, KafkaConsumer}
import retryagain.common.database.DatabasePool
import retryagain.messaging.{IngressTopics, IngressWriterDefault}
import java.nio.charset.StandardCharsets.UTF_8
import scala.concurrent.duration.*
import scala.jdk.CollectionConverters.*

object BulkRetryMain extends IOApp.Simple:
  private def repeat(task: IO[Unit]): IO[Unit] = task
    .handleErrorWith(e =>
      IO.println(s"Retrying bulk worker task after ${e.getClass.getSimpleName}") *> IO.sleep(2.seconds)
    )
    .foreverM

  def run: IO[Unit] = IO.blocking(ConfigFactory.load()).flatMap { config =>
    val settings = config.getConfig("retryagain.bulk")
    val kafka    = config.getConfig("retryagain.ingress")
    val routes   = IngressTopics.load(kafka)
    val origin   = settings.getString("topic")
    val dead     = settings.getString("dlq")
    require(
      Set(origin, dead, routes.dlq).size == 3 && !routes.services.contains(origin) && !routes.services.contains(dead)
    )
    val consumer = ConsumerSettings[IO, Array[Byte], Array[Byte]]
      .withProperties(IngressWriterDefault.properties(kafka).asScala.toMap)
      .withGroupId(settings.getString("group"))
      .withAutoOffsetReset(AutoOffsetReset.Earliest)
      .withEnableAutoCommit(false)
      .withProperty("isolation.level", "read_committed")
    val resources = for
      pool     <- DatabasePool.resource(settings.getConfig("database"))
      producer <- IngressWriterDefault.resource(kafka)
    yield (pool, producer)
    resources.use { (pool, producer) =>
      val registry = new BulkRetryRegistryDefault:
        override lazy val dataSource = pool
        override lazy val topic      = origin
        override lazy val dlq        = dead
        override lazy val ingress    = routes
        override lazy val writer     = producer
      val worker = registry.worker
      val consume = KafkaConsumer
        .stream(consumer)
        .subscribeTo(origin, dead, routes.dlq)
        .partitionedRecords
        .map(_.evalMap { item =>
          val r = item.record
          val headers = List("reason", "source-topic", "source-partition", "source-offset").flatMap { name =>
            r.headers(name).flatMap(h => Option(h.value)).map(bytes => name -> new String(bytes, UTF_8))
          }.toMap
          val key = Option(r.key).fold("")(bytes => new String(bytes, UTF_8))
          worker.consume(BulkRecord(r.topic, r.partition, r.offset, key, r.value, headers)) *> item.offset.commit
        })
        .parJoinUnbounded
        .compile
        .drain
      def poll(next: IO[Boolean]) = repeat(next.flatMap(found => if found then IO.unit else IO.sleep(250.millis)))
      List(
        repeat(consume),
        poll(worker.publishBatch),
        poll(worker.publishLetter),
        repeat(registry.repository.expire *> IO.sleep(1.minute))
      ).parSequence_.void
    }
  }
