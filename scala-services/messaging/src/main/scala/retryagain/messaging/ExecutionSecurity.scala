package retryagain.messaging

import com.typesafe.config.Config
import java.nio.charset.StandardCharsets
import java.util.{Base64, Properties}

object ExecutionSecurity:
  def configure(props: Properties, config: Config): Unit =
    val protocol = config.getString("protocol")
    val fields   = List("username", "password", "ca")
    protocol match
      case "PLAINTEXT" =>
        require(!fields.exists(config.hasPath), "Refusing Kafka credentials on plaintext transport")
      case "SASL_SSL" =>
        def quoted(key: String): String =
          val value = config.getString(key)
          require(value.nonEmpty && !value.exists(_.isControl), "Invalid Kafka credential")
          "\"" + value.replace("\\", "\\\\").replace("\"", "\\\"") + "\""
        val login = "org.apache.kafka.common.security.plain.PlainLoginModule required"
        props.setProperty("security.protocol", protocol)
        props.setProperty("sasl.mechanism", "PLAIN")
        props.setProperty("sasl.jaas.config", s"$login username=${quoted("username")} password=${quoted("password")};")
        props.setProperty("ssl.endpoint.identification.algorithm", "https")
        val ca = config.getString("ca")
        if ca != "SYSTEM" then
          val pem = new String(Base64.getDecoder.decode(ca), StandardCharsets.US_ASCII)
          require(pem.startsWith("-----BEGIN CERTIFICATE-----"), "Invalid Kafka CA")
          props.setProperty("ssl.truststore.type", "PEM")
          props.setProperty("ssl.truststore.certificates", pem)
        ()
      case _ => throw new IllegalArgumentException("Unsupported Kafka protocol")
