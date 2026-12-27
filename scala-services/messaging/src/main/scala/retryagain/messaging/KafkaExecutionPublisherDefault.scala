package retryagain.messaging

import cats.effect.IO
import cats.effect.Resource
import org.apache.kafka.clients.producer.KafkaProducer
import org.apache.kafka.clients.producer.ProducerRecord
import org.apache.kafka.common.serialization.ByteArraySerializer
import org.apache.kafka.common.serialization.StringSerializer
import retryagain.smithy.api.receiver.ExecutionRequest

import java.util.Properties

trait KafkaExecutionPublisherDefault extends KafkaExecutionPublisher:
  lazy val producer: KafkaProducer[String, Array[Byte]]
  lazy val topic: String
  def publish(request: ExecutionRequest): IO[Unit] = IO.blocking {
    val key    = ExecutionJson.key(request)
    val record = new ProducerRecord[String, Array[Byte]](topic, key, ExecutionJson.encode(request).toArray)
    producer.send(record).get()
    ()
  }

object KafkaExecutionPublisherDefault:
  def resource(servers: String, destination: String, security: com.typesafe.config.Config): Resource[IO, KafkaExecutionPublisher] =
    Resource
      .make(IO.blocking {
        val props = new Properties()
        ExecutionSecurity.configure(props, security)
        props.setProperty("bootstrap.servers", servers)
        props.setProperty("acks", "all")
        props.setProperty("enable.idempotence", "true")
        props.setProperty("max.block.ms", "5000")
        props.setProperty("request.timeout.ms", "5000")
        props.setProperty("delivery.timeout.ms", "15000")
        new KafkaProducer[String, Array[Byte]](props, new StringSerializer(), new ByteArraySerializer())
      })(client => IO.blocking(client.close()))
      .map { client =>
        new KafkaExecutionPublisherDefault:
          override lazy val producer = client
          override lazy val topic    = destination
      }
