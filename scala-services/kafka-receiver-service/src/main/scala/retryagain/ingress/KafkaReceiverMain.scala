package retryagain.ingress

import cats.effect.{IO, IOApp}
import com.typesafe.config.ConfigFactory
import fs2.kafka.{AutoOffsetReset, ConsumerSettings, KafkaConsumer}
import retryagain.common.database.DatabasePool
import retryagain.messaging.{IngressTopics, IngressWriterDefault}
import scala.concurrent.duration.*
import scala.jdk.CollectionConverters.*

object KafkaReceiverMain extends IOApp.Simple:
  def run: IO[Unit] = IO.blocking(ConfigFactory.load()).flatMap { config =>
    val kafka    = config.getConfig("retryagain.ingress")
    val settings = config.getConfig("retryagain.kafka-receiver")
    val routes   = IngressTopics.load(kafka)
    val names    = routes.services.keys.toList
    val attempts = settings.getInt("unknown-retries")
    val pause    = settings.getDuration("retry-delay").toMillis.millis
    require(attempts >= 0 && attempts <= 10 && pause >= Duration.Zero && pause <= 10.seconds)
    val properties = IngressWriterDefault.properties(kafka).asScala.toMap
    val consumer = ConsumerSettings[IO, Array[Byte], Array[Byte]]
      .withProperties(properties)
      .withGroupId(kafka.getString("group"))
      .withAutoOffsetReset(AutoOffsetReset.Earliest)
      .withEnableAutoCommit(false)
      .withProperty("isolation.level", "read_committed")
    val resources = for
      pool     <- DatabasePool.resource(settings.getConfig("database"))
      producer <- IngressWriterDefault.resource(kafka)
    yield (pool, producer)
    resources.use { (pool, producer) =>
      val registry = new KafkaReceiverRegistryDefault:
        override lazy val dataSource = pool
        override lazy val topics     = routes
        override lazy val writer     = producer
        override lazy val retries    = attempts
        override lazy val delay      = pause
      val consume = KafkaConsumer
        .stream(consumer)
        .subscribeTo(names.head, names.tail*)
        .partitionedRecords
        .map(_.evalMap { item =>
          val r = item.record
          registry.receiver.process(IngressRecord(r.topic, r.partition, r.offset, r.key, r.value), item.offset.commit)
        })
        .parJoinUnbounded
        .compile
        .drain
      consume.handleErrorWith { e =>
        IO.println(s"Restarting ingress consumer after ${e.getClass.getSimpleName}") *> IO.sleep(2.seconds)
      }.foreverM
    }
  }
