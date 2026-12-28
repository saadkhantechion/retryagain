# retryagain

[User guide](docs/USER_GUIDE.md) · [Walk through your first retry](docs/USER_GUIDE.md#walk-through-your-first-retry)

RetryAgain — Enterprise Transaction Recovery as a Service.  
`Failures are inevitable. Recovery should be automatic.`

## Customer release candidates

Build with Docker, Compose v2, Python 3, Java and sbt. Use a fresh version for each build. The release command refuses to overwrite an existing archive.

```sh
make release VERSION=0.1.0-dev.2
make release-check VERSION=0.1.0-dev.2
```

Look under `.tmp/releases/` for the tarball and SHA-256 checksum. The archive contains generated native-packager Docker contexts for five workloads, the tenant console, the OnPrem CDK entry points, notices and an application SBOM. It excludes the SaaS platform. See the [customer guide](distribution/README.md) and [redistribution review](distribution/REDISTRIBUTION.md).

The verification command checks the extracted manifest, synthesizes the bundled OnPrem runtime and exercises a throwaway Compose deployment. It checks an authenticated callback read before and after restoring to a new database. Synthetic V002 and V003 scripts are mounted only into the rehearsal process. The release still ships V001. Review the resulting license metadata and test actual historical releases after the first production freeze.

## Management console

Use **Archives** in the tenant console to preview, queue and schedule [archival of resolved retry history](docs/ACCESS_AND_RETENTION.md#tenant-archive-jobs). MS16 changes the prerelease V001 baseline. Use a fresh development database and preserve existing data before replacing a volume.

Run `make localsaas-up` from the project root to build and launch the [local SaaS stack](local-saas-compose.yaml). Open [the console](http://127.0.0.1:4173) and use the temporary operator token printed in your terminal. It expires after 15 minutes. Run the target again to issue a fresh token. If you configure external [verification settings](docs/ACCESS_AND_RETENTION.md), use your own operator token instead.

Use the separate platform administrator token at the [platform dashboard](http://127.0.0.1:4174) to [onboard customers](docs/CONSOLE.md#platform-dashboard). The [standalone migrator](docs/multi-tenancy.md#ms12c-provisioning) provisions a separate business schema for each tenant. Business tokens require a signed `tenantId`. The APIs support [dedicated and shared hostname routing](docs/multi-tenancy.md#ms12d-request-authentication). Set the same tenant domain on all three APIs and both [delivery workers](docs/multi-tenancy.md#ms12e-scheduling-and-delivery) for shared routing. Drain earlier Kafka references before upgrading. **Existing public data stays in place and is not copied to the default tenant.**

Open **API clients** to register a local sender, issue its one-time secret and rotate credentials. See the [client credentials example](docs/authentication.md). Run `make clients-demo` to exercise the complete local lifecycle in a disposable stack. Customer-owned issuers handle provisioning separately.

To rebuild and replace one running service, use `make localsaas-update SERVICE=retry-mgmt-service`. You can also specify `retry-receiver`, `tenant-console`, `retry-platform-service` or `platform-console`. The original `retry-console` name still works. Run `make localsaas-help` for examples. The update retains the current port and token verification settings. It does not renew expired tokens or run database migrations. Expect a short interruption for the selected service. Refresh your browser after a console update.

**Submit failure** opens with editable JSON for a Billing policy when available, otherwise the first configured policy or Billing / Invoices if none exists. You can paste JSON, drop a file or load a fresh example. Choose **Generate test token** to fill the sender field for the service in the JSON. You can switch services without restarting. With external authentication, paste a matching sender token. See [authentication](docs/authentication.md). Create a callback and matching retry policy before your first submission.

The HTTP receiver listens on localhost port 8080, management on 8081 and platform on 8083. Override the ports with RECEIVER_PORT, CONSOLE_PORT, MANAGEMENT_PORT, PLATFORM_PORT and PLATFORM_CONSOLE_PORT. PostgreSQL stays internal. Flyway runs once before the APIs start. The stack starts without sample data or delivery workers. Run `make localsaas-down` to remove the containers while keeping the database volume.

Run `make console-demo` from the root for a disposable dashboard with 36 sample transactions. Open the printed URL and paste the temporary operator token. See [console setup and workflows](docs/CONSOLE.md) for the configured stack and local development.

## API access

Configure [token verification and retention](docs/ACCESS_AND_RETENTION.md) before starting the APIs. Both services require a trusted issuer, audience and RSA public key. The recovery demo creates its own short-lived credentials.

## Tenant recovery demo

Run `make tenant-recovery-demo` from the project root with Docker and sbt available. This builds the worker, receiver and migration images, then runs an isolated PostgreSQL and Kafka stack with a local HTTP callback recorder. It creates its own project and removes the project volumes on exit. See [restart and replay checks](docs/multi-tenancy.md#ms12g-restart-and-replay).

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

## Repository layout

- [CDK applications](cdk/README.md) provide JSON-configured prerequisite and runtime stacks for SaaS platform, SaaS tenant and OnPrem. Run `make cdk-test` or `make saas-tenant-runtime-synth ENV=dev`.
- [AWS rollout and dashboards](cdk/runtime.md) covers publishing images, running Flyway, serving both consoles and verifying deployment health.
- [Parameter Store contract](cdk/runtime-contract/README.md) documents infrastructure discovery for each deployment.
- `tenant-console/` contains the React and TypeScript operator console.
- `platform-console/` contains the independent SaaS customer onboarding console.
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
| common | Shared transaction, callback and policy service and repository traits with ScalikeJDBC implementations |
| persistence | Persistence module for scheduler and executor dependencies |
| migrator | Standalone Flyway job and schema-only pre-release baseline |
| receiver | Cats Effect IOApp, Smithy4s http4s routes and Ember server |
| messaging | Execution-reference JSON codec and Kafka publisher and consumer |
| scheduler | Scheduling interface for scoped claims and outbox writes |
| executor | Execution leases, attempt history and HTTP, Kafka and Kinesis delivery |
| platform | SaaS tenant administration and provisioning readiness on /platform/tenants |
| management | Callback and retry policy CRUD adapters (management profile), policy administration interface |
| acceptance-tests | Cucumber scenarios and step definitions, with sbt project ID `acceptanceTests` |

The receiver runs by default. Flyway creates the schema without inserting data. The [callback](scala-services/smithydef/src/main/smithy/mgmt-api-callback.smithy) and [policy](scala-services/smithydef/src/main/smithy/mgmt-api-policy.smithy) contracts define [callback and policy operations](docs/CALLBACKS_AND_POLICIES.md). Management runs separately on localhost:8081 with the management Compose profile. Management requires the retryagain.manage scope. Use synthetic data locally. No Kafka broker or callback delivery is needed for the current tests.

## Changing a contract

Edit [transactions.smithy](scala-services/smithydef/src/main/smithy/transactions.smithy) for messages and [receiver-api.smithy](scala-services/smithydef/src/main/smithy/receiver-api.smithy) for HTTP operations and errors. From `scala-services/`, run `sbt smithydef/compile` to regenerate the Scala code. Generated files stay under `target/`. Run `sbt Test/compile` to check all consumers.

From the repository root, run `python3 scripts/export-openapi.py` after local compilation to write `scala-services/target/receiver.openapi.json`. Use this export for API consumers. The raw Smithy4s 0.19.14 OpenAPI output assumes JSON responses and lists only the default success code. The export documents both response representations and HTTP 200 replay behavior.

The generated `ReceiverService[IO]` is implemented by `ReceiverServiceDefault`. Smithy4s builds the http4s routes. The v1 compatibility middleware preserves sender fields for duplicate comparison, limits requests to one MiB and returns plain text by default. Smithy clients explicitly request `Accept: application/json` and receive JSON strings for modeled results.

## Wiring and tests

Follow the [Scala Techion DI template](https://github.com/saadkhantechion/scala-techion/blob/main/di-template/README.md). Implementation traits declare lazy dependencies. `ReceiverRegistryDefault` and `ManagementRegistryDefault` inject them using their self references. Cats Effect Resource acquires and releases HikariCP and Ember. Keep resource acquisition out of lazy values and run blocking SQL through `IO.blocking`.

From `scala-services/`, run `sbt 'receiver/Test/runMain retryagain.receiver.RegistryCheckMain'` to exercise the generated client and routes against a repository override. The [JUnit runner](scala-services/acceptance-tests/src/test/scala/cucumber/features/CucumberTestRunner.scala) runs the sequential functional suites including Access.feature and Retention.feature. Glue and resources live under `acceptance-tests/src/test`. The report is `scala-services/acceptance-tests/target/cucumber.html`.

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

Run `make help` to list commands. `make ftest-up` creates the retryagain_ftests database if it is missing from an existing volume. `make ftest-run` invokes the JUnit Cucumber runner directly through sbt. You can repeat it while PostgreSQL is running. Before each suite run, JUnit resets public, platform and the known tenant fixture schemas in `retryagain_ftests` and applies the platform and tenant baselines. Business scenarios start on the default tenant. Keep only disposable test data in this database. The scenarios call management routes in memory. For a standalone run with automatic database setup and cleanup, use `./scala-services/build.sh`.

For an IDE run, use `make ftest-up` from the project root, then launch CucumberTestRunner. Defaults are localhost:5432, database retryagain_ftests, user postgres, password demo. Before each scenario, the hook clears all application tables and resets identity sequences while preserving Flyway history. Use `make ftest-down` to stop the local test stack and retain its volume.

### Functional-test coverage

From the project root, run `make ftest-up`, then `make coverage`. On success, macOS opens the aggregate HTML report in your default browser. Run `make ftest-down` when finished.

The alias cleans prior results, enables scoverage, compiles all modules, runs the JUnit Cucumber suite via `ftest-all`, writes an aggregate report and turns coverage off. The generated Smithy4s module is excluded. The console prints the HTML report path under `scala-services/target/out/jvm/scala-*/root/classes/scoverage-report/index.html`. In an interactive sbt shell, run `coverageOff` if an earlier step fails.

## Scheduler

See the [scheduler lifecycle and sequence diagrams](docs/scheduler.md). From scala-services, build and start the polling worker with a fresh development database.

```sh
sbt --server migrator/Docker/publishLocal scheduler/Docker/publishLocal
docker compose --profile scheduler up -d scheduler
```

Assign policies and start the scheduler through the [management API](docs/CALLBACKS_AND_POLICIES.md). The worker polls every second with a batch size of 100 by default. Configure SCHEDULER_POLL_INTERVAL and SCHEDULER_BATCH_SIZE through application.conf overrides. The scheduler profile includes a single-node Apache Kafka broker with a persistent volume for local development. The worker publishes Smithy execution references to `retryagain.execution.v1`. Override the broker and topic with `KAFKA_BOOTSTRAP_SERVERS` and `KAFKA_EXECUTION_TOPIC`. The executor uses the same internal broker and topic settings.

Run `make kafka-test` for the [private TLS broker recovery tests](cdk/kafka.md) using disposable local Docker resources.

Run `bash scripts/check-kafka.sh` from the repository root after building the images. It starts a disposable Compose project, stops the broker, checks that a failed publication remains pending, restarts Kafka and compares the consumed execution UUID with PostgreSQL. The script removes its own volumes on exit. The JUnit suite uses a controlled publisher with real PostgreSQL and requires no Kafka installation.

## Callback executor

From scala-services, use a fresh development database and start both workers with the local broker.

```sh
sbt --server migrator/Docker/publishLocal scheduler/Docker/publishLocal executor/Docker/publishLocal
docker compose --profile scheduler --profile executor up -d scheduler executor
```

The default consumer group is `retryagain-executor-v1`. Set `KAFKA_EXECUTOR_GROUP` to override it. See [callback configuration](docs/CALLBACKS_AND_POLICIES.md) for destination references. Start only in a trusted environment. Management can configure arbitrary HTTP URLs reachable from the executor.

Run `bash scripts/check-executor.sh` from the repository root after building the images. This disposable Compose check exercises the scheduler, internal Kafka topic, executor and all three callback types. It uses a separate callback topic on the local Kafka broker and a Python container for HTTP and a simulated Kinesis PutRecord endpoint. Synthetic credentials and the JSON protocol override apply only to this check. It requires no AWS account.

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

The functional build runs `Receiver.feature`, `Callback.feature`, `Policy.feature` and `Scheduler.feature`. It stores the callback without contacting the destination. The previous root command `bash scripts/check-callback.sh` delegates to `scala-services/build.sh`.

For manual use from `scala-services/` after building, run `docker compose up -d --wait management` with a fresh Compose project. Users supply an HTTP or HTTPS URL in each callback definition. Send `POST /management/callbacks` with `Content-Type: application/json; version=1.0` and `Accept: application/json`. Expect HTTP 201 with an ID and a callback object. Rebuild the receiver before using it with this revised V001.

## Local development on macOS

With Docker running and your SDKMAN environment active, run `bash scripts/check.sh` from the project root. It compiles the modules, runs the registry check, builds the local migrator and receiver images with sbt-native-packager and checks receiver health after PostgreSQL starts. From `scala-services/`, use `docker compose logs api` to diagnose startup issues and `docker compose down` to stop containers. PostgreSQL data persists.

To build just the images, run this from `scala-services/`. The `publishLocal` tasks only use the local Docker daemon.

```bash
sbt ';migrator/Docker/publishLocal;receiver/Docker/publishLocal;management/Docker/publishLocal'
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

## Project planning

See [milestones and progress](PROGRESS.md) for the current work and acceptance criteria, and the [feature tracker](docs/FEATURE_TRACKER.md) for implementation evidence.

Run `make readiness-demo` to exercise alerts, load and restart recovery. See the [operational runbook](docs/operational-readiness.md).
