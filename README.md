# retryagain
RetryAgain — Enterprise Transaction Recovery as a Service.  Failures are inevitable. Recovery should be automatic.

## Repository layout

- `cdk-prerequisite/` and `cdk-runtime/` reserve separate AWS CDK projects. Both are currently documentation only.
- `scala-services/` owns the multi-project sbt build and native-packager image definitions. The table below describes the 11 subprojects.
- Run Docker Compose and the functional test build from `scala-services/`.

For local compilation on macOS, with SDKMAN initialized and a local `.sdkmanrc` at the repository root, run:

```bash
sdk env
cd scala-services
sbt Test/compile
```

This task generates the Smithy4s sources and compiles all modules and tests. Cucumber runs under JUnit 4 on the host. Compose provides PostgreSQL. The When step creates the management registry and passes an http4s request built from the scenario directly to its routes.

The sbt launcher reads `scala-services/project/build.properties`. The check script requires sbt and a local JDK. Both images run the packaged application on a Java 21 JRE.

## Scala modules

| Directory | Responsibility |
| --- | --- |
| smithydef | Smithy models, generated Scala service interfaces, JSON schemas and types |
| contracts | Decode the wire envelope, enforce payload rules and map to domain commands |
| domain | Immutable scope, transaction key, commands, receipts and rejections |
| common | Shared callback and policy service and repository traits with ScalikeJDBC implementations |
| persistence | ScalikeJDBC transaction repository backed by PostgreSQL and HikariCP |
| migrator | Flyway runner, single pre-release baseline and optional local demo policy |
| receiver | Cats Effect IOApp, Smithy4s http4s routes and Ember server |
| messaging | Execution-reference JSON codec and Kafka publisher and consumer interfaces |
| scheduler | Scheduling interface for scoped claims and outbox writes |
| executor | Execution and callback interfaces |
| management | Callback and retry policy CRUD adapters (management profile), policy administration interface |
| acceptance-tests | Cucumber scenarios and step definitions, with sbt project ID `acceptanceTests` |

The receiver runs by default. It starts Flyway with the local demo fixture. The [callback](scala-services/smithydef/src/main/smithy/mgmt-api-callback.smithy) and [policy](scala-services/smithydef/src/main/smithy/mgmt-api-policy.smithy) contracts define [callback and policy operations](docs/CALLBACKS_AND_POLICIES.md). Management runs separately on localhost:8081 with the management Compose profile. It has no authentication. Use synthetic data only. No Kafka broker or callback delivery is needed for the current tests.

## Changing a contract

Edit [transactions.smithy](scala-services/smithydef/src/main/smithy/transactions.smithy) for messages and [receiver.smithy](scala-services/smithydef/src/main/smithy/receiver.smithy) for HTTP operations and errors. From `scala-services/`, run `sbt smithydef/compile` to regenerate the Scala code. Generated files stay under `target/`. Run `sbt Test/compile` to check all consumers.

From the repository root, run `python3 scripts/export-openapi.py` after local compilation to write `scala-services/target/receiver.openapi.json`. Use this export for API consumers. The raw Smithy4s 0.19.14 OpenAPI output assumes JSON responses and lists only the default success code. The export documents both response representations and HTTP 200 replay behavior.

The generated `ReceiverService[IO]` is implemented by `ReceiverServiceDefault`. Smithy4s builds the http4s routes. The v1 compatibility middleware preserves sender fields for duplicate comparison, limits requests to one MiB and returns plain text by default. Smithy clients explicitly request `Accept: application/json` and receive JSON strings for modeled results.

## Wiring and tests

Follow the [Scala Techion DI template](https://github.com/saadkhantechion/scala-techion/blob/main/di-template/README.md). Implementation traits declare lazy dependencies. `RegistryDefault` injects them using its self reference. Cats Effect Resource acquires and releases HikariCP and Ember. Keep resource acquisition out of lazy values and run blocking SQL through `IO.blocking`.

From `scala-services/`, run `sbt 'receiver/Test/runMain retryagain.receiver.RegistryCheck'` to exercise the generated client and routes against a repository override. The [JUnit runner](scala-services/acceptance-tests/src/test/scala/cucumber/features/CucumberTestRunner.scala) selects the callback feature by default. Glue and resources live under `acceptance-tests/src/test`. The report is `scala-services/acceptance-tests/target/cucumber.html`.

## Functional tests

From the project root with Docker running, use:

```bash
sdk env
cd scala-services
./build.sh
```

The script starts only PostgreSQL 16 via `compose-ftests.yaml`, waits for readiness and runs the JUnit CucumberTestRunner. JUnit applies Flyway. The test opens no management HTTP port. The build removes its own database, volume and network on exit, including on failure. Development data in `compose.yaml` is separate.

For an IDE run, start `docker compose -f compose-ftests.yaml up -d --wait` from `scala-services/`, then launch CucumberTestRunner. Defaults are localhost:5432, database and user postgres, password demo. The one-record scenario expects an empty callbacks table. Use `docker compose -f compose-ftests.yaml down -v` to discard that manual test database when finished.

## Pre-release database

Keep all schema and optional demo SQL in `V001__registration.sql` until the first production release. Flyway supplies the includeDemo placeholder. The local receiver enables it. Freeze V001 at release and start subsequent changes at V002.

After a baseline change, old volumes can fail Flyway validation. Use a fresh Compose project to preserve prior data, for example `docker compose -p retryagain-baseline up -d api` after rebuilding the receiver image. Stop any other receiver on port 8080 first.

## Callback service

The callback build uses `management/Callback.feature`. It stores the callback without contacting the destination. The previous root command `bash scripts/check-callback.sh` delegates to `scala-services/build.sh`.

For manual use from `scala-services/` after building, run `docker compose up -d --wait management` with a fresh Compose project. Set `CALLBACK_URLS` to a comma-separated list of approved HTTPS URLs. The default allows the billing example. Send `POST /management/callbacks` with `Content-Type: application/json; version=1.0` and `Accept: application/json`. Expect HTTP 201 with an ID and a callback object. Rebuild the receiver before using it with this revised V001.

## Local development on macOS

With Docker running and your SDKMAN environment active, run `bash scripts/check.sh` from the project root. It compiles the modules, runs the registry check, builds the local receiver image with sbt-native-packager and checks receiver health after PostgreSQL starts. From `scala-services/`, use `docker compose logs api` to diagnose startup issues and `docker compose down` to stop containers. PostgreSQL data persists.

To build just the images, run this from `scala-services/`. The `publishLocal` tasks only use the local Docker daemon.

```bash
sbt ';receiver/Docker/publishLocal;management/Docker/publishLocal'
```

Local development only. Use synthetic payloads. The receiver has no authentication and uses a seeded policy. This milestone records retries but does not deliver callbacks. See [feature status](docs/FEATURE_TRACKER.md).

## Try a failure and acknowledgment

```bash
for status in FAILED SUCCESS; do
  curl -i -H 'Content-Type: application/json' http://localhost:8080/v1/transactions -d "{
    \"contractVersion\":\"1.0\",
    \"transactionUUID\":\"459d4063-fbae-41d5-96cf-9b70aa90f311\",
    \"transactionServiceName\":\"BillingService\",
    \"transactionGroupName\":\"InvoiceGeneration\",
    \"transactionTimestamp\":\"2026-12-25T12:00:00Z\",
    \"transactionStatus\":\"$status\",
    \"transactionPayload\":{\"amount\":10}
  }"
done
```

A fresh request returns 202 PENDING. Success returns 200 RESOLVED. Replaying the same failure after success returns 200 RESOLVED. A success message may omit transactionPayload.

## Project planning

See [milestones and progress](PROGRESS.md) for the current work and acceptance criteria, and the [feature tracker](docs/FEATURE_TRACKER.md) for implementation evidence.
