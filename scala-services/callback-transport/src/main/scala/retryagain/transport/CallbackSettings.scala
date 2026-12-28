package retryagain.transport

import com.typesafe.config.{Config, ConfigUtil}
import retryagain.smithy.api.callback.*
import java.util.{Base64, Properties}
import java.nio.charset.StandardCharsets.UTF_8
import java.net.{URI, URLEncoder}
import java.net.http.{HttpClient, HttpRequest, HttpResponse}
import java.time.Duration
import scala.jdk.CollectionConverters.*
import smithy4s.Document.*
import smithy4s.json.Json

final class CallbackSettings(config: Config):
  private def path(section: String, key: String) = ConfigUtil.joinPath(section, key)
  private def optional(c: Config, key: String)   = Option.when(c.hasPath(key))(c.getString(key))
  private def keys(section: String) =
    if config.hasPath(section) then config.getObject(section).keySet.asScala.toList.sorted else Nil

  def catalog: List[CallbackCredential] =
    def entries(section: String, transport: String, allowed: Set[String], fallback: String) =
      keys(section).map { ref =>
        val kind = optional(config, path(section, ref) + ".type").getOrElse(fallback)
        CallbackCredential(ref, transport, if allowed.contains(kind) then kind else "unknown")
      }
    entries("http", "http", Set("basic", "bearer", "apiKey", "headers", "oauth2", "authorization"), "authorization") ++
      entries("kafkaAuth", "kafka", Set("PLAIN", "SCRAM-SHA-256", "SCRAM-SHA-512", "TLS"), "TLS") ++
      keys("profiles").map(CallbackCredential(_, "aws", "AWS profile"))

  private def basic(user: String, pass: String) =
    "Basic " + Base64.getEncoder.encodeToString(s"$user:$pass".getBytes(UTF_8))

  def headers(v: HttpDestination, fetch: HttpRequest => String): Map[String, String] =
    v.authRef.fold(Map.empty[String, String]) { ref =>
      val c = config.getConfig(path("http", ref))
      require(v.url == c.getString("url") && URI.create(v.url).getScheme == "https")
      def value(k: String) =
        val raw = c.getString(k)
        require(raw.nonEmpty && !raw.exists(_.isControl))
        raw
      def custom(name: String, secret: String) =
        require(name.matches("[A-Za-z0-9_-]+"))
        val key = name.toLowerCase(java.util.Locale.ROOT)
        require(
          !key.startsWith("x-transaction-") && !Set(
            "authorization",
            "content-type",
            "content-length",
            "host",
            "idempotency-key",
            "connection",
            "upgrade",
            "transfer-encoding",
            "proxy-authorization"
          ).contains(key)
        )
        name -> secret
      def auth(text: String) = Map("Authorization" -> text)
      optional(c, "type").getOrElse("authorization") match
        case "authorization" => auth(value("authorization"))
        case "basic"         => auth(basic(value("username"), value("password")))
        case "bearer"        => auth("Bearer " + value("token"))
        case "apiKey"        => Map(custom(value("header"), value("value")))
        case "headers" =>
          val names = c.getObject("headers").keySet.asScala
          require(names.nonEmpty)
          names.map(k => custom(k, value(path("headers", k)))).toMap
        case "oauth2" =>
          val uri = URI.create(value("tokenUrl"))
          require(uri.getScheme == "https" && uri.getHost != null && uri.getUserInfo == null && uri.getFragment == null)
          def encode(s: String) = URLEncoder.encode(s, UTF_8)
          val body = "grant_type=client_credentials" + optional(c, "scope").fold("")(s => "&scope=" + encode(s))
          val req = HttpRequest
            .newBuilder(uri)
            .timeout(Duration.ofSeconds(8))
            .header("Authorization", basic(encode(value("clientId")), encode(value("clientSecret"))))
            .header("Content-Type", "application/x-www-form-urlencoded")
            .POST(HttpRequest.BodyPublishers.ofString(body))
            .build()
          auth("Bearer " + fetch(req))
        case _ => throw new IllegalArgumentException("Unknown HTTP credential type")
    }

  def authorize(builder: HttpRequest.Builder, v: HttpDestination, http: HttpClient): Unit =
    val values = headers(
      v,
      req =>
        val res = http.send(req, HttpResponse.BodyHandlers.ofString(UTF_8))
        require(res.statusCode() == 200)
        Json.readDocument(res.body()) match
          case Right(DObject(fields)) =>
            fields.get("access_token") match
              case Some(DString(token)) if token.nonEmpty && !token.exists(_.isControl) => token
              case _ => throw new IllegalArgumentException("Token missing")
          case _ => throw new IllegalArgumentException("Invalid token response")
    )
    values.foreach((k, value) => builder.header(k, value))

  def kafka(v: KafkaDestination): Properties =
    def normalize(s: String) = s.split(",", -1).map(_.trim).mkString(",")
    val servers =
      v.bootstrapServers.map(normalize).getOrElse(config.getString(path("kafka", v.clusterRef.getOrElse(""))))
    val protocol = v.securityProtocol.getOrElse("PLAINTEXT")
    val props    = new Properties()
    def set(k: String, value: String): Unit =
      props.setProperty(k, value); ()
    set("bootstrap.servers", servers)
    set("security.protocol", protocol)
    require(Set("SSL", "PLAINTEXT", "SASL_SSL").contains(protocol))
    require(protocol != "SASL_SSL" || v.authRef.isDefined)
    v.authRef.foreach { ref =>
      val c = config.getConfig(path("kafkaAuth", ref))
      require(v.clusterRef.isEmpty && normalize(c.getString("bootstrapServers")) == servers && protocol != "PLAINTEXT")
      val mechanism = optional(c, "type").getOrElse("TLS")
      set("ssl.endpoint.identification.algorithm", "https")
      optional(c, "caPem").foreach { ca =>
        set("ssl.truststore.type", "PEM")
        set("ssl.truststore.certificates", ca)
      }
      if c.hasPath("certificatePem") || c.hasPath("privateKeyPem") then
        set("ssl.keystore.type", "PEM")
        set("ssl.keystore.certificate.chain", c.getString("certificatePem"))
        set("ssl.keystore.key", c.getString("privateKeyPem"))
      if mechanism == "TLS" then require(protocol == "SSL")
      else
        require(protocol == "SASL_SSL")
        val module = mechanism match
          case "PLAIN"                           => "plain.PlainLoginModule"
          case "SCRAM-SHA-256" | "SCRAM-SHA-512" => "scram.ScramLoginModule"
          case _                                 => throw new IllegalArgumentException("Unknown SASL mechanism")
        def quoted(k: String) =
          val raw = c.getString(k)
          require(raw.nonEmpty && !raw.exists(_.isControl))
          "\"" + raw.replace("\\", "\\\\").replace("\"", "\\\"") + "\""
        set("sasl.mechanism", mechanism)
        set(
          "sasl.jaas.config",
          s"org.apache.kafka.common.security.$module required username=${quoted("username")} password=${quoted("password")};"
        )
    }
    props
