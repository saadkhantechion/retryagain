# Management API

Operators use this service to configure callbacks and retry policies, manage API clients, control scheduling and request recovery operations. It implements the [Smithy management APIs](../smithydef/src/main/smithy) and also evaluates alerts and delivers notifications.

Management stores archive runs in PostgreSQL. Scheduling defaults to the [standalone archive worker](../archive-service/README.md). [EventBridge mode](../../docs/ACCESS_AND_RETENTION.md#eventbridge-configuration) manages a Scheduler target and dispatches manual runs to Lambda. The [bulk retry worker](../bulk-retry-worker-service/README.md) handles bulk recovery requests.

See [callback and policy examples](../../docs/CALLBACKS_AND_POLICIES.md).

## Runtime

The HTTP server listens on port 8081. Operators can use the [management contracts](../smithydef/src/main/smithy) to inspect retry history, pause a group or request a replay. The [alert worker](../../docs/ALERTS.md) runs in this process.

[ManagementMain](src/main/scala/retryagain/management/ManagementMain.scala) loads [application.conf](src/main/resources/application.conf). From `scala-services/`, run `sbt managementService/compile` to compile this module.
