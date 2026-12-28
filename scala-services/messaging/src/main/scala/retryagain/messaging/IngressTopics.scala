package retryagain.messaging

import com.typesafe.config.{Config, ConfigFactory, ConfigParseOptions, ConfigSyntax}
import retryagain.smithy.api.receiver.TransactionEnvelope
import scala.jdk.CollectionConverters.*

final case class IngressTopics(services: Map[String, String], dlq: String):
  private val destinations = services.map(_.swap)
  require(services.nonEmpty && services.values.forall(!_.isBlank), "Configure an ingress service for each topic")
  require(destinations.size == services.size, "Each service must use one ingress topic")
  require(!services.contains(dlq), "DLQ cannot be an ingress topic")
  require(
    (services.keys.toList :+ dlq).forall(t => t.matches("[A-Za-z0-9._-]{1,249}") && t != "." && t != ".."),
    "Invalid Kafka topic"
  )

  def destination(service: String): Option[String] = destinations.get(service)

object IngressTopics:
  val maxBytes = 1024 * 1024

  def key(e: TransactionEnvelope): String =
    s"${e.transactionServiceName.value}/${e.transactionGroupName.value}/${e.transactionUUID}"

  def load(c: Config): IngressTopics =
    val topics = if c.hasPath("mappings") && c.getString("mappings").nonEmpty then
      val parsed =
        ConfigFactory.parseString(c.getString("mappings"), ConfigParseOptions.defaults().setSyntax(ConfigSyntax.JSON))
      parsed.root.keySet.asScala.iterator
        .map(t => t -> parsed.getString(com.typesafe.config.ConfigUtil.joinPath(t)))
        .toMap
    else Map(c.getString("topic") -> c.getString("service"))
    IngressTopics(topics, c.getString("dlq"))
