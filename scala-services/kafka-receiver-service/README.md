# Kafka receiver

This consumer registers transaction events from Kafka. It checks each envelope against the configured service for the topic and the expected record key, then submits valid events through the same transaction logic as the [HTTP receiver](../receiver-service/README.md).

Rejected records go to the ingress dead-letter topic with a reason. The consumer commits the offset after it finishes handling the record. The [bulk retry worker](../bulk-retry-worker-service/README.md) supports operator-requested redelivery.

## Runtime

Configure the mapping between ingress topics and services before sending events. See [Kafka ingress](../../docs/KAFKA_INGRESS.md) for the message format and deployment settings.

[KafkaReceiverMain](src/main/scala/retryagain/ingress/KafkaReceiverMain.scala) loads [application.conf](src/main/resources/application.conf). From `scala-services/`, run `sbt kafkaReceiverService/compile` to compile this module.
