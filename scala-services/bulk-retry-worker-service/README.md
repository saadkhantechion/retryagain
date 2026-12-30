# Bulk retry worker

This worker processes bulk retries requested through the [management API](../management-service/README.md). It claims batches from PostgreSQL, publishes work to Kafka and processes batch messages. Failed batches can be routed to a dead-letter topic.

It also indexes rejected ingress records for recovery. Before republishing a selected record, it checks that the original topic still maps to the envelope’s service and that the record key matches. The [Kafka receiver](../kafka-receiver-service/README.md) processes the redelivery.

## Runtime

A bulk request schedules eligible retries in batches. The [scheduler](../scheduler-service/README.md) and [executor](../executor-service/README.md) handle the subsequent callback attempts.

[BulkRetryMain](src/main/scala/retryagain/bulk/BulkRetryMain.scala) loads [application.conf](src/main/resources/application.conf). From `scala-services/`, run `sbt bulkRetryWorkerService/compile` to compile this module.
