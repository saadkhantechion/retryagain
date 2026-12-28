package retryagain.messaging

import cats.effect.{IO, Resource}
import com.typesafe.config.Config
import org.apache.kafka.clients.producer.{KafkaProducer, ProducerRecord}
import org.apache.kafka.common.serialization.{ByteArraySerializer, StringSerializer}
import java.nio.charset.StandardCharsets.UTF_8
import java.util.Properties

trait IngressWriterDefault extends IngressWriter:
  lazy val producer: KafkaProducer[String, Array[Byte]]

  def send(topic: String, key: String, value: Array[Byte], headers: Map[String, String]): IO[Unit] =
    IO.blocking {
      val record = new ProducerRecord[String, Array[Byte]](topic, key, value)
      headers.foreach((name, v) => record.headers.add(name, v.getBytes(UTF_8)))
      producer.send(record).get()
      ()
    }

object IngressWriterDefault:
  def properties(config: Config): Properties =
    val props = new Properties()
    ExecutionSecurity.configure(props, config)
    props.setProperty("bootstrap.servers", config.getString("servers"))
    props

  def resource(config: Config): Resource[IO, IngressWriter] =
    Resource
      .fromAutoCloseable(IO.blocking {
        val props = properties(config)
        props.setProperty("acks", "all")
        props.setProperty("enable.idempotence", "true")
        props.setProperty("max.block.ms", "5000")
        props.setProperty("request.timeout.ms", "5000")
        props.setProperty("delivery.timeout.ms", "15000")
        props.setProperty("max.request.size", "2097152")
        new KafkaProducer[String, Array[Byte]](props, new StringSerializer(), new ByteArraySerializer())
      })
      .map { client =>
        new IngressWriterDefault:
          override lazy val producer = client
      }
