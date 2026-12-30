# Callback executor

The executor consumes scheduled retry references from Kafka. It checks that the work is still current, acquires an execution lease and loads the payload. It releases the database connection before calling the configured destination and records the attempt afterward.

Delivery supports HTTP, Kafka, Kinesis, SQS, SNS and a no-op destination. Only the originating application can confirm business success. A callback can already be in flight when that confirmation arrives, so handlers must be idempotent.

## Runtime

The [scheduler](../scheduler-service/README.md) publishes the references this worker consumes. A successful delivery records an attempt. The transaction stays eligible for further retries until the application reports success or the policy stops retries.

[ExecutorMain](src/main/scala/retryagain/executor/ExecutorMain.scala) loads [application.conf](src/main/resources/application.conf). From `scala-services/`, run `sbt executorService/compile` to compile this module.
