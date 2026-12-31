# RetryAgain

RetryAgain is a self-hosted service for retrying failed business transactions. **It works with synchronous and asynchronous applications in any language** as long as they can report failures over HTTP or Kafka and provide a callback destination for retries.

A synchronous HTTP service can expose a retry endpoint. An asynchronous worker can consume retries from a Kafka topic or an SQS queue. You can also mix the two. For example, a web API can report a failed request over HTTP and have a background worker retry it later through SQS.

[Quick start](#quick-start) · [API integration](docs/api/README.md) · [Architecture](#architecture) · [User guide](docs/USER_GUIDE.md) · [AWS deployment](cdk/README.md) · [Apache 2.0](LICENSE)

## API-first integration

**The console is optional.** Provision callbacks, policies and schedulers from CI/CD, report failures from application code and trigger bulk retries from an incident response workflow. The management and receiver APIs use separate permissions so applications can report outcomes without administrative access.

Start with the [API integration guide](docs/api/README.md) for authentication, curl and Python examples. With the local stack running, use `make api-docs` to explore both APIs in [Swagger UI](http://127.0.0.1:8090).

[Management OpenAPI](docs/api/management.openapi.json) · [Receiver OpenAPI](docs/api/receiver.openapi.json) · [Postman collection](docs/api/retryagain.postman_collection.json)

## Why RetryAgain?

Suppose a billing service times out while posting an invoice. The invoice might still be processed, and resending it immediately could create a duplicate. Meanwhile, the support team needs to know what failed, whether anyone has retried it and whether the invoice eventually went through.

With RetryAgain, the billing service reports the failure once. A policy can schedule up to three retries, 60 seconds apart. If billing reports success before the first retry, RetryAgain skips it. If the attempts run out, an operator can inspect the history and replay the invoice after the downstream system recovers.

**Delivery and recovery are separate events.** An HTTP 204 means the callback accepted the retry. The console shows **Passed** once the application reports `SUCCESS` with the same service, group and transaction ID. Use that identity to make the receiving handler idempotent because delivery can happen more than once.

## Features

- **Report failures and successes** through [HTTP](scala-services/smithydef/src/main/smithy/receiver-api.smithy) or [Kafka](docs/KAFKA_INGRESS.md). Keep application-specific payloads as JSON, XML, plain text or Base64.
- **Define [retry policies](docs/CALLBACKS_AND_POLICIES.md)** by service and group. Set attempt limits, fixed intervals or backoff, then assign policies to schedulers you can start and stop.
- **Deliver retries** to HTTP endpoints, Kafka brokers, Kinesis, SQS or SNS. A no-op callback lets you exercise scheduling without sending data anywhere.
- **Investigate and [recover transactions](docs/RECOVERY_OPERATIONS.md)** in the console. Inspect the original payload and attempt history, replay one transaction or filter by service, group, state and time range for a bulk retry.
- **Operate the system** with scoped API clients, audit history, [alerts](docs/ALERTS.md), reports and [retention controls](docs/ACCESS_AND_RETENTION.md).

## Quick start

Run the full stack on a trusted development machine with synthetic data. The default demo includes a local token issuer and a Python HTTP callback. You need no AWS account or external callback endpoint.

Install Git, Make, Bash, Python 3, a JDK, sbt and Docker with Compose v2 supporting `--wait`. Start Docker. The [SDKMAN configuration](scala-services/.sdkmanrc) lists the project's Java and sbt versions. The console builds inside a Node container.

### 1. Start the stack

```sh
git clone https://github.com/saadkhantechion/retryagain.git
cd retryagain
make local-up
```

The first run downloads dependencies, builds the images and runs database migrations. Leave `RETRYAGAIN_AUTH_*` unset for demo authentication. Use fresh volumes for a new installation. The pre-release schema does not automatically import older databases.

Open the [console](http://127.0.0.1:4173) and paste the **operator token** printed at startup. The **sender token** is for submitting transactions. Tokens expire after 15 minutes. Run `make local-token` to display the current operator token.

Run [native Playwright browser tests](e2e-tests/README.md) with `make e2e-install` and `make e2e-local`.

### 2. Watch an invoice recover

From the repository root, run the following command while the stack is up.

```sh
make local-http-demo
```

The demo creates a callback, policy and scheduler, then submits a failed invoice. The scheduler triggers a retry. The bundled Python service receives it at `/retry` and reports `SUCCESS` to the receiver.

Look for `Verified HTTP 204 and SUCCESS` in the terminal. In **Overview**, open the **Passed** transaction and inspect the original invoice payload and the HTTP 204 attempt.

To configure everything yourself, follow the [console walkthrough](docs/USER_GUIDE.md#walk-through-your-first-retry). It uses a no-op callback so you can submit the success message yourself.

### 3. Explore or stop the stack

| Command | What it does |
| --- | --- |
| `make local-demo` | Runs three no-op attempts without a success message and verifies `EXHAUSTED`. |
| `make local-kafka-demo` | Exercises Kafka ingestion and acknowledgment. |
| `make local-bulk-demo` | Verifies batch retries, pause and resume. |
| `make local-ps` | Shows service health. |
| `make local-update SERVICE=retry-mgmt-service` | Rebuilds and restarts a single service. |
| `make local-down` | Stops the stack and preserves its data volumes. |

If startup fails, check Docker and the default loopback ports for the console (4173), receiver (8080) and management API (8081). See [local-compose.yaml](local-compose.yaml) for the service definitions.

## Architecture

```mermaid
flowchart LR
    App[Client application] -->|POST /transactions| HTTP[HTTP receiver]
    App -->|Kafka input topic| Ingest[Kafka receiver]
    HTTP --> DB[(PostgreSQL)]
    Ingest --> DB
    UI[Operator console] --> API[Management API]
    API --> DB
    API -->|Bulk jobs| Jobs[Kafka bulk retry topic]
    Jobs --> Bulk[Bulk retry worker]
    Bulk --> DB
    Scheduler -->|Claim due retries and write outbox| DB
    DB -->|Outbox records| Relay[Outbox relay]
    Relay --> Queue[Kafka execution topic]
    Queue --> Executor
    Executor <-->|Payload and attempt history| DB
    Executor -->|Retry| Target[Callback destination]
    Target -->|Application reports SUCCESS| HTTP
```

1. **Ingestion.** Both receivers record transactions in PostgreSQL. The service name, group name and transaction ID tie a later acknowledgment to the original failure.
2. **Scheduling.** The [scheduler](docs/scheduler.md) evaluates assigned policies, due times, remaining attempts and expiry. It claims eligible work and writes an outbox record in the same database transaction.
3. **Execution.** The relay publishes a reference to Kafka. The executor checks that the work is current, loads the original payload, calls the destination and records the outcome.
4. **Recovery.** A success message closes the transaction. Without one, the policy determines the next attempt, exhaustion or expiry. Operators can review and intervene through the management API.

The [React and TypeScript console](retry-console/) uses the [Scala services](scala-services/) built with Cats Effect, http4s and Smithy4s. ScalikeJDBC handles database access. Flyway runs as a separate migration job. For self-hosting on AWS, see the [CDK stacks](cdk/README.md) and [deployment runbook](cdk/runtime.md).

## Developer reference

Expand a section for build instructions, test commands and service configuration.

<details>
<summary>Packaging, API access and isolated recovery demos</summary>

## Customer release candidates

Build with Docker, Compose v2, Python 3, Java and sbt. Use a fresh version for each build. The release command refuses to overwrite an existing archive.

```sh
make release VERSION=0.1.0-dev.2
make release-check VERSION=0.1.0-dev.2
```

Look under `.tmp/releases/` for the tarball and SHA-256 checksum. The archive contains generated native-packager Docker contexts for the Scala workloads, the console, the OnPrem CDK entry points, notices and an application SBOM. See the [customer guide](distribution/README.md) and [redistribution review](distribution/REDISTRIBUTION.md).

The verification command checks the extracted manifest, synthesizes the bundled OnPrem runtime and exercises a throwaway Compose deployment. It checks an authenticated callback read before and after restoring to a new database. Synthetic V002 and V003 scripts are mounted only into the rehearsal process. The release still ships V001. Review the resulting license metadata and test actual historical releases after the first production freeze.

## API access

Configure [token verification and retention](docs/ACCESS_AND_RETENTION.md) before starting the APIs. Both services require a trusted issuer, audience and RSA public key. The recovery demo creates its own short-lived credentials.

## Recovery demo

With Docker running and the toolchain from `scala-services/.sdkmanrc` active, run this from the repository root.

```sh
make recovery-demo
```

The target builds five local service images and runs [the recovery check](scripts/check-recovery.sh) in an isolated Compose project. To reuse previously built images, run `bash scripts/check-recovery.sh`. Use a Docker Compose version supporting `!reset` to keep API ports internal. The check prints PostgreSQL attempt history and removes its own containers and volumes on exit.

A synthetic billing service creates callbacks, policies and a scheduler through management, then registers five failures through the receiver. The demo uses one allowed retry per transaction.

| Billing case | Expected result | Callback count |
| --- | --- | --- |
| Before | SUCCESS after publication and before consumption suppresses delivery | 0 |
| During | SUCCESS received during the HTTP callback remains terminal after HTTP 200 | 1 |
| Restart | HTTP 200 leaves the retry exhausted until SUCCESS after the receiver and workers restart | 1 |
| Timeout | HTTP exceeds the executor deadline and the only attempt is exhausted | 1 |
| Expiry | Deadline passes before the first due time | 0 |

A fresh executor group reads all four published Kafka records from the beginning. The check waits for the committed offset to reach four with zero lag, then verifies unchanged callback counts and exactly three attempt rows. The demo uses a local single-partition topic. It requires no customer endpoints or cloud credentials.

## Operator recovery

Run `make operator-demo` to extend the recovery demo with correlation lookup, pause, resume, manual replay and audit verification. See the [operator API guide](docs/RECOVERY_OPERATIONS.md) for request bodies and replay rules. MS10 updates the prerelease V001 schema. Use a fresh database and preserve any development data you need.

</details>

<details>
<summary>Repository layout, Scala modules and contracts</summary>

## Repository layout

- [CDK](cdk/README.md) contains the prerequisite and runtime stacks.
- [AWS rollout and dashboards](cdk/runtime.md) covers publishing images, running Flyway, serving the console and verifying deployment health.
- [Parameter Store contract](cdk/runtime-contract/README.md) documents infrastructure discovery for each deployment.
- `retry-console/` contains the React and TypeScript operator console.
- `scala-services/` owns the multi-project sbt build and native-packager image definitions. The table below describes the subprojects.
- Run Docker Compose and the functional test build from `scala-services/`.

For local compilation on macOS, with SDKMAN initialized and a local `.sdkmanrc` in `scala-services/`, run the following commands.

```bash
cd scala-services
sdk env
sbt Test/compile
```

This task generates the Smithy4s sources and compiles all modules and tests. Cucumber runs under JUnit 4 on the host. Compose provides PostgreSQL. The When step creates the management registry and passes an http4s request built from the scenario directly to its routes.

The sbt launcher reads `scala-services/project/build.properties`. The check script requires sbt and a local JDK. The Scala service images run the packaged application on a Java 21 JRE.

## Scala modules

| Directory | Responsibility |
| --- | --- |
| [smithydef](scala-services/smithydef/README.md) | Smithy models, generated Scala service interfaces, JSON schemas and types |
| [common](scala-services/common/README.md) | [Shared business packages](scala-services/common/src/main/scala/retryagain/common) group services and repositories with their implementations. Shared database utilities live in `retryagain.common.database`. |
| [migrator-service](scala-services/migrator-service/README.md) | Standalone Flyway job and schema-only pre-release baseline |
| [receiver-service](scala-services/receiver-service/README.md) | Cats Effect IOApp, Smithy4s http4s routes and Ember server |
| [kafka-receiver-service](scala-services/kafka-receiver-service/README.md) | Consumes incoming transaction messages from Kafka |
| [bulk-retry-worker-service](scala-services/bulk-retry-worker-service/README.md) | Processes operator-requested bulk retries in batches |
| [scheduler-service](scala-services/scheduler-service/README.md) | Scheduling interface for scoped claims and outbox writes |
| [executor-service](scala-services/executor-service/README.md) | Execution leases, attempt history and HTTP, Kafka, Kinesis, SQS, SNS and no-op delivery |
| [archive-service](scala-services/archive-service/README.md) | Standalone background worker that polls PostgreSQL for [archive jobs](docs/ACCESS_AND_RETENTION.md#archive-jobs) on a timer |
| [management-service](scala-services/management-service/README.md) | Management APIs, archive requests and [alert evaluation and notification delivery](docs/ALERTS.md) |
| [cucumber-tests](scala-services/cucumber-tests/README.md) | Cucumber scenarios and step definitions, with sbt project ID `cucumberTests` |

The `common` module also contains the `retryagain.domain` business values, `retryagain.contracts` wire decoders, `retryagain.messaging` Kafka clients and `retryagain.transport` callback clients.

See the [callback and policy operations](docs/CALLBACKS_AND_POLICIES.md) for management API examples.

## Changing a contract

Edit [transactions.smithy](scala-services/smithydef/src/main/smithy/transactions.smithy) for messages and [receiver-api.smithy](scala-services/smithydef/src/main/smithy/receiver-api.smithy) for HTTP operations and errors. From `scala-services/`, run `sbt smithydef/compile` to regenerate the Scala code. Generated files stay under `target/`. Run `sbt Test/compile` to check all consumers.

Run `make openapi` at the repository root to refresh the [published API files](docs/api/README.md#maintain-the-reference). Run `make openapi-check` to check for drift before committing.

The generated `ReceiverService[IO]` is implemented by `ReceiverServiceDefault`. Smithy4s builds the http4s routes. The v1 compatibility middleware preserves sender fields for duplicate comparison, limits requests to one MiB and returns plain text by default. Smithy clients explicitly request `Accept: application/json` and receive JSON strings for modeled results.

### Receiver replay and concurrency

A transaction is identified by service, group and UUID together. Different services and groups can reuse a UUID. For a given key, PostgreSQL commits the original failure and its retry state together.

| Submission | Receiver response |
| --- | --- |
| First failure for a configured scope | 202 PENDING or 202 MANUAL for a [manual-only policy](docs/CALLBACKS_AND_POLICIES.md#advanced-retry-policies) |
| Exact replay of a registered failure | 200 with its current retry state |
| Different failure envelope for the same key while original data is retained | 409 without overwriting the winner |
| Success for a registered transaction | 200 RESOLVED. Repeated success preserves the first accepted success timestamp. |
| Success with no visible registration in that scope | 404. No acknowledgment is stored. |

If the first failure and success overlap, success can arrive before the failure commits. After a 404, confirm registration and resubmit the success. Once success is acknowledged, replaying the original failure cannot reopen the transaction. Preserve the original timestamp and sender fields on failure replay.

[ReceiverReliability.feature](scala-services/cucumber-tests/src/test/resources/cucumber/features/ReceiverReliability.feature) runs concurrent exchanges inside individual sequential scenarios. Each batch uses a fresh receiver and pool against the same test database. The [Docker recovery check](scripts/check-recovery.sh) also restarts the receiver, scheduler and executor and replays the original messages.

</details>

<details>
<summary>Configuration, functional tests, load checks and coverage</summary>

## Wiring and tests

Follow the [Scala Techion DI template](https://github.com/saadkhantechion/scala-techion/blob/main/di-template/README.md). Implementation traits declare lazy dependencies. `ReceiverRegistryDefault` and `ManagementRegistryDefault` inject them using their self references. Cats Effect Resource acquires and releases HikariCP and Ember. Keep resource acquisition out of lazy values and run blocking SQL through `IO.blocking`.

From `scala-services/`, run `sbt 'receiverService/Test/runMain retryagain.receiver.RegistryCheckMain'` to exercise the generated client and routes against a repository override. The [JUnit runner](scala-services/cucumber-tests/src/test/scala/cucumber/features/CucumberTestRunner.scala) runs the sequential functional suites including Access.feature and Retention.feature. Glue and resources live under `cucumber-tests/src/test`. The report is `scala-services/cucumber-tests/target/cucumber.html`.

## Scala configuration

Typesafe Config loads each module’s `application.conf`. The receiver, migrator and management service use `src/main/resources`. Acceptance tests use `src/test/resources`. The keys are scoped under `retryagain.receiver`, `retryagain.migrator`, `retryagain.management` and `retryagain.ftests` so test defaults stay isolated.

Define defaults in HOCON and place optional overrides such as `url = ${?POSTGRES_URL}` after the default. Set environment variables on the process or container that runs the JVM.

| Variable | Default |
| --- | --- |
| POSTGRES_URL | Services use `jdbc:postgresql://db/postgres`. Tests use `jdbc:postgresql://127.0.0.1:5432/retryagain_ftests`. |
| POSTGRES_USER | postgres |
| POSTGRES_PASSWORD | Required for services. Tests default to demo. |
| POSTGRES_POOL_SIZE | 8 for both services |

## Archive and purge

In **Archives & purge**, set the archive schedule and preview which transactions qualify. The separate global purge policy keeps history for 180 days after archiving by default. Weekly purging starts disabled. Manual purge requires a preview and typed confirmation. [Review deletion boundaries, scheduling and recovery](docs/ACCESS_AND_RETENTION.md#level-1-purge).

## Functional tests

| Environment | Compose file | What runs |
| --- | --- | --- |
| Functional tests | [compose-ftests.yaml](scala-services/compose-ftests.yaml) | PostgreSQL and Floci. The JUnit runner exercises module code in its JVM, including SQS delivery through the production callback sender. |
| Local demo | [local-compose.yaml](local-compose.yaml) | `make local-up` with demo authentication starts the application modules, console, Kafka, PostgreSQL, Floci and demo helpers. Floci listens on loopback port 4567 by default (`DEMO_FLOCI_PORT`). |

Run `./build.sh` from `scala-services/` for an isolated test stack with random loopback ports and automatic teardown. The default runner selects Callback, Policy, Receiver, Scheduler and RetryLifecycle. Run `./build.sh --archive-lambda` from the same directory for the [archive Lambda integration scenarios](scala-services/archive-service/README.md#eventbridge-scheduler-and-lambda). They use AWS CLI v2 and a dedicated Docker socket override for Floci. Ordinary tests and the demo do not mount the socket.

From the project root with Docker running, use:

```bash
sdk env
make ftest-up
make ftest-run
make ftest-down
```

Run `make help` to list commands. `make ftest-up` creates the retryagain_ftests database if it is missing from an existing volume. `make ftest-run` invokes the JUnit Cucumber runner directly through sbt. You can repeat it while both dependencies are running. Before each suite run, JUnit resets the retryagain schema in the isolated retryagain_ftests database and runs Flyway before the suite.

For an IDE run, use `make ftest-up` from the project root, then launch CucumberTestRunner. For direct IDE runs set `AWS_ACCESS_KEY_ID=test` and `AWS_SECRET_ACCESS_KEY=test`. The forked sbt tests set these automatically. Floci defaults to `http://127.0.0.1:4566` (`FLOCI_ENDPOINT`). Database defaults are localhost:5432, database retryagain_ftests, user postgres, password demo. Before each scenario, the hook clears all application tables and resets identity sequences while preserving Flyway history. Use `make ftest-down` to stop the local test stack and retain its volume.

### Load checks

Run `make load-test` at the project root with Docker running. It runs the three [load scenarios](docs/PERFORMANCE.md) with isolated PostgreSQL through the JUnit runner.

To run only the standalone archive batch scenarios from `scala-services/`, use the JUnit runner through the build script.

```sh
CUCUMBER_FEATURES=classpath:cucumber/features/Archive.feature ./build.sh
```

The archive scenarios seed PostgreSQL directly. Each When invokes `ArchiveBatchRepositoryDefault.tick` without starting the polling loop or an HTTP server. Management and retention checks are separate in `ArchiveAdministration.feature`.

### Functional-test coverage

From the project root, run `make ftest-up`, then `make coverage`. On success, macOS opens the aggregate HTML report in your default browser. Run `make ftest-down` when finished.

The alias cleans prior results, enables scoverage, compiles all modules, runs the JUnit Cucumber suite via `ftest-all`, writes an aggregate report and turns coverage off. The generated Smithy4s module is excluded. The console prints the HTML report path under `scala-services/target/out/jvm/scala-*/root/classes/scoverage-report/index.html`. In an interactive sbt shell, run `coverageOff` if an earlier step fails.

</details>

<details>
<summary>Scheduler, executor, migrations and local API examples</summary>

## Scheduler

See the [scheduler lifecycle and sequence diagrams](docs/scheduler.md). From scala-services, build and start the polling worker with a fresh development database.

```sh
sbt --server migratorService/Docker/publishLocal schedulerService/Docker/publishLocal
docker compose --profile scheduler up -d scheduler
```

Assign policies and start the scheduler through the [management API](docs/CALLBACKS_AND_POLICIES.md). The worker polls every second with a batch size of 100 by default. Configure SCHEDULER_POLL_INTERVAL and SCHEDULER_BATCH_SIZE through application.conf overrides. The scheduler profile includes a single-node Apache Kafka broker with a persistent volume for local development. The worker publishes Smithy execution references to `retryagain.execution.v1`. Override the broker and topic with `KAFKA_BOOTSTRAP_SERVERS` and `KAFKA_EXECUTION_TOPIC`. The executor uses the same internal broker and topic settings.

Run `make kafka-test` for the [private TLS broker recovery tests](cdk/kafka.md) using disposable local Docker resources.

Run `bash scripts/check-kafka.sh` from the repository root after building the images. It starts a disposable Compose project, stops the broker, checks that a failed publication remains pending, restarts Kafka and compares the consumed execution UUID with PostgreSQL. The script removes its own volumes on exit. The JUnit suite uses a controlled publisher with real PostgreSQL and requires no Kafka installation.

## Callback executor

From scala-services, use a fresh development database and start both workers with the local broker.

```sh
sbt --server migratorService/Docker/publishLocal schedulerService/Docker/publishLocal executorService/Docker/publishLocal managementService/Docker/publishLocal
docker compose --profile scheduler --profile executor up -d scheduler executor
```

The default consumer group is `retryagain-executor-v1`. Set `KAFKA_EXECUTOR_GROUP` to override it. See [callback configuration](docs/CALLBACKS_AND_POLICIES.md) for destination references. Start only in a trusted environment. Management can configure arbitrary HTTP URLs reachable from the executor.

See [callback authentication](docs/CALLBACK_AUTH.md) for credentials, Kafka TLS and SASL, cross-account profiles, and endpoint overrides. Use **Callbacks → Test connection** before assigning a policy. Run `bash scripts/check-callback-auth.sh` from the root with OpenSSL and keytool to verify local TLS authentication. It generates temporary certificates and synthetic credentials.

Run `bash scripts/check-executor.sh` after building the images. It also verifies that connection checks leave attempt counts unchanged. The disposable Docker stack verifies HTTP, direct and aliased Kafka topics, Kinesis, and standard and FIFO SQS and SNS requests. It uses a local broker and a Python sink with synthetic AWS credentials. See [callback configuration](docs/CALLBACKS_AND_POLICIES.md).

## Database migrations

The migrator is a one-shot Cats Effect application. Compose waits for PostgreSQL health and a successful migrator exit before starting the receiver or management. A failed migration blocks startup. Both application images are independent of Flyway.

Build the local migrator image and run it independently from the project root.

```bash
sdk env
(cd scala-services && sbt migratorService/Docker/publishLocal)
make db-up
make db-migrate
make db-down
```

`db-migrate` also ensures PostgreSQL is ready. It uses the current local image, so rebuild after editing migration files. `db-down` stops just the development database and retains its volume. Use it after dependent services have stopped. The functional-test stack is separate.

For an external database, supply POSTGRES_URL, POSTGRES_USER and POSTGRES_PASSWORD to the migrator process and run `sbt migratorService/run` from `scala-services/`. Run it once per deployment and require exit code zero before launching applications. Local Compose uses the same demo credentials for each container. Deployments can provide separate credentials for schema changes and application queries.

## Pre-release database

Keep schema changes in `V001__registration.sql` until the first production release. Each functional test scenario creates its own data. Freeze V001 at release and start subsequent changes at V002.

After a baseline change, old volumes can fail Flyway validation. Use a fresh Compose project to preserve prior data, for example `docker compose -p retryagain-baseline up -d api` after rebuilding the migrator and receiver images. Stop any other receiver on port 8080 first.

## Callback service

The active functional checks cover `Receiver.feature`, `Callback.feature`, `Policy.feature`, `Scheduler.feature`, `RetryLifecycle.feature` and `Archive.feature`. It stores the callback without contacting the destination. The previous root command `bash scripts/check-callback.sh` delegates to `scala-services/build.sh`.

For manual use from `scala-services/` after building, run `docker compose up -d --wait management` with a fresh Compose project. Users supply an HTTP or HTTPS URL in each callback definition. Send `POST /management/callbacks` with `Content-Type: application/json; version=1.0` and `Accept: application/json`. Expect HTTP 201 with an ID and a callback object. Rebuild the receiver before using it with this revised V001.

## Local development on macOS

With Docker running and your SDKMAN environment active, run `bash scripts/check.sh` from the project root. It compiles the modules, runs the registry check, builds the local migrator and receiver images with sbt-native-packager and checks receiver health after PostgreSQL starts. From `scala-services/`, use `docker compose logs api` to diagnose startup issues and `docker compose down` to stop containers. PostgreSQL data persists.

To build just the images, run this from `scala-services/`. The `publishLocal` tasks only use the local Docker daemon.

```bash
sbt ';migratorService/Docker/publishLocal;receiverService/Docker/publishLocal;managementService/Docker/publishLocal'
```

Use synthetic payloads for local development. Only receiver health is public. See [feature status](docs/FEATURE_TRACKER.md).

## Transaction storage

The envelope is JSON. For FAILED, supply a non-null `transactionPayload`. Send native JSON directly or use a JSON string for XML, text or Base64. PostgreSQL stores only the payload in `transactions.original` as text. Strings are decoded without interpreting their contents. Native JSON retains its source representation and compares by JSON value on replay. Send a string when exact text matters.

Optional `transactionMetadata` must be a JSON object. The `metadata` JSONB column and the `contract_version`, `correlation_id`, `failure_code` and `failure_message` columns are derived from the original envelope without its payload. This context stays unchanged when SUCCESS updates the status and occurrence time.

## Try a failure and acknowledgment

Set SENDER_TOKEN to a valid retryagain.submit access token bound to BillingService. Using an operator token, create a callback and a policy for `BillingService` and `InvoiceGeneration` through the [management API](docs/CALLBACKS_AND_POLICIES.md).

```bash
for status in FAILED SUCCESS; do
  curl -i -H "Authorization: Bearer $SENDER_TOKEN" -H 'Content-Type: application/json; version=1.0' http://localhost:8080/transactions -d "{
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

</details>

## Project planning

See [milestones and progress](docs/PROGRESS.md) for the current work and acceptance criteria, and the [feature tracker](docs/FEATURE_TRACKER.md) for implementation evidence.

Run `make readiness-demo` to exercise alerts, load and restart recovery. See the [operational runbook](docs/operational-readiness.md).

## License

RetryAgain is licensed under the [Apache License, Version 2.0](LICENSE). Third-party components retain their respective licenses.
