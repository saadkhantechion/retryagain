# retryagain
RetryAgain — Enterprise Transaction Recovery as a Service.  
`Failures are inevitable. Recovery should be automatic.`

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

The sbt launcher reads `scala-services/project/build.properties`. The check script requires sbt and a local JDK. All three images run the packaged application on a Java 21 JRE.

## Scala modules

| Directory | Responsibility |
| --- | --- |
| smithydef | Smithy models, generated Scala service interfaces, JSON schemas and types |
| contracts | Decode the wire envelope, enforce payload rules and map to domain commands |
| domain | Immutable scope, transaction key, commands, receipts and rejections |
| common | Shared callback and policy service and repository traits with ScalikeJDBC implementations |
| persistence | ScalikeJDBC transaction repository backed by PostgreSQL and HikariCP |
| migrator | Standalone Flyway job and schema-only pre-release baseline |
| receiver | Cats Effect IOApp, Smithy4s http4s routes and Ember server |
| messaging | Execution-reference JSON codec and Kafka publisher and consumer interfaces |
| scheduler | Scheduling interface for scoped claims and outbox writes |
| executor | Execution and callback interfaces |
| management | Callback and retry policy CRUD adapters (management profile), policy administration interface |
| acceptance-tests | Cucumber scenarios and step definitions, with sbt project ID `acceptanceTests` |

The receiver runs by default. Flyway creates the schema without inserting data. The [callback](scala-services/smithydef/src/main/smithy/mgmt-api-callback.smithy) and [policy](scala-services/smithydef/src/main/smithy/mgmt-api-policy.smithy) contracts define [callback and policy operations](docs/CALLBACKS_AND_POLICIES.md). Management runs separately on localhost:8081 with the management Compose profile. It has no authentication. Use synthetic data only. No Kafka broker or callback delivery is needed for the current tests.

## Changing a contract

Edit [transactions.smithy](scala-services/smithydef/src/main/smithy/transactions.smithy) for messages and [receiver.smithy](scala-services/smithydef/src/main/smithy/receiver.smithy) for HTTP operations and errors. From `scala-services/`, run `sbt smithydef/compile` to regenerate the Scala code. Generated files stay under `target/`. Run `sbt Test/compile` to check all consumers.

From the repository root, run `python3 scripts/export-openapi.py` after local compilation to write `scala-services/target/receiver.openapi.json`. Use this export for API consumers. The raw Smithy4s 0.19.14 OpenAPI output assumes JSON responses and lists only the default success code. The export documents both response representations and HTTP 200 replay behavior.

The generated `ReceiverService[IO]` is implemented by `ReceiverServiceDefault`. Smithy4s builds the http4s routes. The v1 compatibility middleware preserves sender fields for duplicate comparison, limits requests to one MiB and returns plain text by default. Smithy clients explicitly request `Accept: application/json` and receive JSON strings for modeled results.

## Wiring and tests

Follow the [Scala Techion DI template](https://github.com/saadkhantechion/scala-techion/blob/main/di-template/README.md). Implementation traits declare lazy dependencies. `ReceiverRegistryDefault` and `ManagementRegistryDefault` inject them using their self references. Cats Effect Resource acquires and releases HikariCP and Ember. Keep resource acquisition out of lazy values and run blocking SQL through `IO.blocking`.

From `scala-services/`, run `sbt 'receiver/Test/runMain retryagain.receiver.RegistryCheckMain'` to exercise the generated client and routes against a repository override. The [JUnit runner](scala-services/acceptance-tests/src/test/scala/cucumber/features/CucumberTestRunner.scala) selects the callback feature by default. Glue and resources live under `acceptance-tests/src/test`. The report is `scala-services/acceptance-tests/target/cucumber.html`.

## Scala configuration

Typesafe Config loads each module’s `application.conf`. The receiver, migrator and management service use `src/main/resources`. Acceptance tests use `src/test/resources`. The keys are scoped under `retryagain.receiver`, `retryagain.migrator`, `retryagain.management` and `retryagain.ftests` so test defaults stay isolated.

Define defaults in HOCON and place optional overrides such as `url = ${?POSTGRES_URL}` after the default. Set environment variables on the process or container that runs the JVM.

| Variable | Default |
| --- | --- |
| POSTGRES_URL | Services use `jdbc:postgresql://db/postgres`. Tests use `jdbc:postgresql://127.0.0.1:5432/retryagain_ftests`. |
| POSTGRES_USER | postgres |
| POSTGRES_PASSWORD | Required for services. Tests default to demo. |
| POSTGRES_POOL_SIZE | 8 for both services |

## Functional tests

From the project root with Docker running, use:

```bash
sdk env
make ftest-up
make ftest-run
make ftest-down
```

Run `make help` to list commands. `make ftest-up` creates the retryagain_ftests database if it is missing from an existing volume. `make ftest-run` invokes the JUnit Cucumber runner directly through sbt. You can repeat it while PostgreSQL is running. Before each suite run, JUnit drops and recreates the public schema in `retryagain_ftests`, including removal of Flyway history, then applies V001. Keep only disposable test data in this database. The scenarios call management routes in memory. For a standalone run with automatic database setup and cleanup, use `./scala-services/build.sh`.

For an IDE run, use `make ftest-up` from the project root, then launch CucumberTestRunner. Defaults are localhost:5432, database retryagain_ftests, user postgres, password demo. Before each scenario, the hook clears all four application tables and resets identity sequences while preserving Flyway history. Use `make ftest-down` to stop the local test stack and retain its volume.

### Functional-test coverage

From the project root, run `make ftest-up`, then `make coverage`. On success, macOS opens the aggregate HTML report in your default browser. Run `make ftest-down` when finished.

The alias cleans prior results, enables scoverage, compiles all modules, runs the JUnit Cucumber suite via `ftest-all`, writes an aggregate report and turns coverage off. The generated Smithy4s module is excluded. The console prints the HTML report path under `scala-services/target/out/jvm/scala-*/root/classes/scoverage-report/index.html`. In an interactive sbt shell, run `coverageOff` if an earlier step fails.

## Database migrations

The migrator is a one-shot Cats Effect application. Compose waits for PostgreSQL health and a successful migrator exit before starting the receiver or management. A failed migration blocks startup. Both application images are independent of Flyway.

Build the local migrator image and run it independently from the project root.

```bash
sdk env
(cd scala-services && sbt migrator/Docker/publishLocal)
make db-up
make db-migrate
make db-down
```

`db-migrate` also ensures PostgreSQL is ready. It uses the current local image, so rebuild after editing migration files. `db-down` stops just the development database and retains its volume. Use it after dependent services have stopped. The functional-test stack is separate.

For an external database, supply POSTGRES_URL, POSTGRES_USER and POSTGRES_PASSWORD to the migrator process and run `sbt migrator/run` from `scala-services/`. Run it once per deployment and require exit code zero before launching applications. Local Compose uses the same demo credentials for each container. Deployments can provide separate credentials for schema changes and application queries.

## Pre-release database

Keep schema changes in `V001__registration.sql` until the first production release. Each functional test scenario creates its own data. Freeze V001 at release and start subsequent changes at V002.

After a baseline change, old volumes can fail Flyway validation. Use a fresh Compose project to preserve prior data, for example `docker compose -p retryagain-baseline up -d api` after rebuilding the migrator and receiver images. Stop any other receiver on port 8080 first.

## Callback service

The callback build uses `management/Callback.feature`. It stores the callback without contacting the destination. The previous root command `bash scripts/check-callback.sh` delegates to `scala-services/build.sh`.

For manual use from `scala-services/` after building, run `docker compose up -d --wait management` with a fresh Compose project. Users supply an HTTP or HTTPS URL in each callback definition. Send `POST /management/callbacks` with `Content-Type: application/json; version=1.0` and `Accept: application/json`. Expect HTTP 201 with an ID and a callback object. Rebuild the receiver before using it with this revised V001.

## Local development on macOS

With Docker running and your SDKMAN environment active, run `bash scripts/check.sh` from the project root. It compiles the modules, runs the registry check, builds the local migrator and receiver images with sbt-native-packager and checks receiver health after PostgreSQL starts. From `scala-services/`, use `docker compose logs api` to diagnose startup issues and `docker compose down` to stop containers. PostgreSQL data persists.

To build just the images, run this from `scala-services/`. The `publishLocal` tasks only use the local Docker daemon.

```bash
sbt ';migrator/Docker/publishLocal;receiver/Docker/publishLocal;management/Docker/publishLocal'
```

Local development only. Use synthetic payloads. The receiver has no authentication. This milestone records retries but does not deliver callbacks. See [feature status](docs/FEATURE_TRACKER.md).

## Try a failure and acknowledgment

First create a callback and a policy for `BillingService` and `InvoiceGeneration` through the [management API](docs/CALLBACKS_AND_POLICIES.md).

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
