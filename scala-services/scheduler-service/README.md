# Retry scheduler

The scheduler uses retry policies and transaction metadata to decide which failures are due. It claims eligible work and records it in a PostgreSQL outbox. The outbox publisher sends versioned references to Kafka so the [executor](../executor-service/README.md) can load the payload at delivery time.

The scheduler also applies payload retention rules. The [archive worker](../archive-service/README.md) handles historical records separately.

## Runtime

The default poll interval is one second. Each poll considers up to 100 records. Set `RESOLVED_RETENTION_DAYS` to enable [payload redaction](../../docs/ACCESS_AND_RETENTION.md#resolved-payload-retention). The default of zero disables the sweep.

[SchedulerMain](src/main/scala/retryagain/scheduler/SchedulerMain.scala) loads [application.conf](src/main/resources/application.conf). From `scala-services/`, run `sbt schedulerService/compile` to compile this module.
