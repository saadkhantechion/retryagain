# Smithy contracts

The [Smithy models](src/main/smithy) define transaction messages and the HTTP operations implemented by the [receiver](../receiver-service/README.md) and [management service](../management-service/README.md). Smithy4s generates the Scala types and service interfaces used by downstream modules.

Edit the models here and run `sbt smithydef/compile` from `scala-services/` to regenerate and compile the contracts. Keep generated sources out of Git. Implement changed operations in the owning service and compile each affected module.

## Choosing a model

- [transactions.smithy](src/main/smithy/transactions.smithy) defines the messages exchanged by producers and workers.
- [receiver-api.smithy](src/main/smithy/receiver-api.smithy) defines the HTTP submission and health operations.
- Each `mgmt-api-<entity>.smithy` file describes one management API. For example, [archive administration](src/main/smithy/mgmt-api-archive.smithy) defines how operators preview and request jobs.

This module generates code during the build and has no running service.
