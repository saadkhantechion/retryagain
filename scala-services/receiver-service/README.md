# HTTP receiver

Applications use `POST /transactions` to register failures and report business success. The receiver validates the request and passes it to the shared transaction service. A new failure returns 202. Replays and acknowledgments return 200.

The console can also use `POST /transactions/kafka`. A 202 on this route means Kafka acknowledged the record. The [Kafka receiver](../kafka-receiver-service/README.md) handles registration asynchronously.

See the [receiver contract](../smithydef/src/main/smithy/receiver-api.smithy) for request types and errors.

## Runtime

The HTTP server listens on port 8080. Use the same service, group and transaction UUID when reporting success as when submitting the failure. The [scheduler](../scheduler-service/README.md) picks up due retries from PostgreSQL.

[ReceiverMain](src/main/scala/retryagain/receiver/ReceiverMain.scala) loads [application.conf](src/main/resources/application.conf). From `scala-services/`, run `sbt receiverService/compile` to compile this module.
