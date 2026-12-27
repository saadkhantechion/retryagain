package retryagain.messaging

import cats.effect.IO
import cats.effect.Resource
import org.apache.kafka.clients.consumer.KafkaConsumer
import org.apache.kafka.common.serialization.ByteArrayDeserializer
import retryagain.smithy.api.receiver.ExecutionRequest

import java.time.Duration
import java.util.Properties
import scala.jdk.CollectionConverters.*

trait KafkaExecutionConsumerDefault extends KafkaExecutionConsumer:
  lazy val security: com.typesafe.config.Config
  lazy val servers: String
  lazy val topic: String
  lazy val group: String

  def consume(handle: ExecutionRequest => IO[Unit]): IO[Unit] =
    Resource
      .fromAutoCloseable(IO.blocking {
        val props = new Properties()
        ExecutionSecurity.configure(props, security)
        props.setProperty("bootstrap.servers", servers)
        props.setProperty("group.id", group)
        props.setProperty("auto.offset.reset", "earliest")
        props.setProperty("enable.auto.commit", "false")
        props.setProperty("max.poll.records", "1")
        new KafkaConsumer[Array[Byte], Array[Byte]](props, new ByteArrayDeserializer(), new ByteArrayDeserializer())
      })
      .use { consumer =>
        val next = IO.blocking(consumer.poll(Duration.ofMillis(500)).iterator().asScala.nextOption()).flatMap {
          case None => IO.unit
          case Some(record) =>
            val decoded = ExecutionJson.verified(record.key(), record.value())
            val action = decoded match
              case Some(request) => handle(request)
              case None =>
                IO.println(s"Skipping malformed execution reference at ${record.partition()}:${record.offset()}")
            action *> IO.blocking(consumer.commitSync())
        }
        IO.blocking(consumer.subscribe(List(topic).asJava)) *> next.foreverM
      }
