# Shared Scala library

This library gives the services a consistent set of domain rules, service interfaces and repository implementations. Transaction operations use the service, transaction group and UUID together. Once the application reports success, later failures and replays cannot reopen the transaction.

Keep pure values and decisions in `retryagain.domain`. The `retryagain.common` packages contain shared services and persistence. Wire decoding, Kafka clients and callback transports live in `retryagain.contracts`, `retryagain.messaging` and `retryagain.transport` respectively.

## Where to start

Follow an incoming message from [TransactionContract](src/main/scala/retryagain/contracts/TransactionContract.scala) to the [domain types](src/main/scala/retryagain/domain/Transaction.scala). The [business packages](src/main/scala/retryagain/common) group each service and repository with its default implementation.

Services depend on this library at build time. It has no standalone process. Run `sbt common/test` from `scala-services/` to compile it and run its unit tests.
