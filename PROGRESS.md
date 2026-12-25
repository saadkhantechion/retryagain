# RetryAgain milestones

**Current milestone — MS03 · Callback configuration**

**Next action —** Decide how callback and policy changes affect scheduled retries before implementing version history. Only Callback.feature is enabled.

[Feature tracker](docs/FEATURE_TRACKER.md) · [Local setup](README.md) · [Design notes](.tmp/brainstorming.md) · [Shared design discussion](https://chatgpt.com/share/6b2e1a18-0d40-83ea-82a1-194566ac215e)

## What we are building

Applications register failed transactions. RetryAgain schedules callbacks under the policy for the originating service and transaction group. Only the application can report business success. Once it does, no later failure, queued message or operator replay may reopen that transaction. A callback already in flight can still finish, so handlers must support idempotency.

We will use Scala 3, Cats Effect, FS2, Smithy4s, http4s, ScalikeJDBC, PostgreSQL and **Kafka**. The system runs locally with Docker Compose and in the customer's AWS account with CDK. Customers own their data and infrastructure. No vendor SaaS is required.

## Implementation layout

Use [brainstorming.md](.tmp/brainstorming.md) as the design reference. The final directory layout in those notes supersedes the earlier proposal for `modules/` and `infra/`. Keep SDKMAN configuration at the root and Compose files and build.sh under scala-services/.

| Milestones | Where the work belongs |
| --- | --- |
| MS01–02 | `smithydef`, `contracts`, `domain`, `receiver`, `persistence`, `migrator` and `acceptance-tests` implement and verify ingestion. |
| MS03–04, MS09–11 | Implement policy administration in `management` using the shared contracts and persistence layer. |
| MS05–08 | Implement the `scheduler`, `messaging` and `executor` ports. Schedule from metadata, send versioned references through Kafka and load payloads in the executor. |
| MS13–15 | Place persistent resources in `cdk-prerequisite/` and service deployment in `cdk-runtime/`. Package the existing migrator as a separate customer upgrade task. |

See the [module guide](README.md#scala-modules) for the current implementation boundaries.

## Local recovery loop

| ID | Status | Deliverable | Acceptance criteria |
| --- | --- | --- | --- |
| MS01 | Complete | Local receiver baseline · RA-001–003 | A fresh Compose stack migrates and becomes healthy. Both existing Cucumber scenarios pass twice against the same database. |
| MS02 | Paused | Transaction contract · RA-001–003 | Test exact duplicates, changed payloads, unknown success, malformed input, concurrent failure and success, and the same UUID across service and group boundaries. Resolved state survives restart. |
| MS02A | Complete | Cats Effect migration · RA-003, RA-011, RA-012 | All 17 original scenarios pass. Verify generated client and routes through a registry override and build both local images via sbt-native-packager. |
| MS03 | In progress | Callback configuration · RA-004 | Create and retrieve HTTP, Kinesis and Kafka callbacks independently of policies. Reject invalid destination configurations. |
| MS04 | Planned | Versioned retry policies · RA-004 | Bind a service/group to an existing callback by ID. Reject missing references. Verify retry counts, fixed and backoff delays and expiry with a controlled clock. Test how edits affect pending work under the agreed versioning rule. |
| MS05 | Planned | Due work and scheduling · RA-005 | Two workers claim each eligible attempt once. Expired leases recover after a crash. Future, paused and resolved work stays idle. |
| MS06 | Planned | Transactional outbox and Kafka · RA-005–006 | Start Kafka in Compose. Commit the claim and outbox record atomically. Recover publication after a broker outage and tolerate a crash after publishing. |
| MS07 | Planned | Callback execution and history · RA-006 | Dispatch via HTTP POST, Kinesis or customer Kafka after checking scope, revision and status. Reject duplicate or stale attempts. Record outcome and timing. Release database connections before HTTP calls or waits. |
| MS08 | Planned | End-to-end recovery · RA-006 | A synthetic service fails, receives a callback and reports SUCCESS. HTTP 2xx alone never resolves it. Test success before dispatch, during delivery and after restart, plus timeout, exhaustion and expiry. |

**First working demo at MS08** — Run the full loop locally and inspect the attempt history. Replay a Kafka record after success and verify that the callback count stays unchanged.

## Operator MVP

| ID | Status | Deliverable | Acceptance criteria |
| --- | --- | --- | --- |
| MS09 | Planned | Access controls and data protection · RA-008 | Authenticate senders and operators, enforce service boundaries, protect callback credentials, redact payloads in logs and test retention rules. |
| MS10 | Planned | Recovery operations · RA-009 | Search by scoped transaction or correlation ID, inspect attempts, pause and resume a group and manually replay eligible failures. Record actor and reason. Reject replay after success. |
| MS11 | Planned | Management console · RA-009 | From the dashboard, inspect backlog and exhausted work, trace one transaction, configure all three callback types, select callbacks in retry policies and perform authorized recovery actions. Verify denied actions. |

## Customer-managed release

| ID | Status | Deliverable | Acceptance criteria |
| --- | --- | --- | --- |
| MS12 | Planned | Operational readiness · RA-010 | Demonstrate lag, callback failures and exhaustion in metrics and alerts. Run a repeatable load and restart exercise and publish measured results and recovery instructions. |
| MS13 | Planned | CDK prerequisite stack · RA-007 | Synthesize and validate customer-owned networking, PostgreSQL, Kafka, secrets and runtime permissions. Document existing-resource inputs, costs and data retention on teardown. |
| MS14 | Planned | CDK runtime stack · RA-007 | Deploy packaged services in an approved test account using prerequisite outputs. Run the MS08 flow and verify health, logs, scaling and rollback. |
| MS15 | Planned | Distribution and upgrades · RA-007 | Verify fresh install, skipped-release migration, backup and restore. Check redistribution licenses, versioned artifacts and customer instructions for Compose and AWS. |

## Later candidates

Custom retry sequences, business calendars, manual-only policies, quarantine workflows, escalation rules and recovery reports. Prioritize these after the operator MVP.

## Decisions and open questions

- **Decided** — Kafka carries execution requests. PostgreSQL holds transaction state and retry eligibility. Consumers must handle redelivery. A stable business identifier protects against duplicate effects if a worker crashes during a callback.
- **During MS03** — Agree on callback schema, destination restrictions and authentication. Use Smithy4s for JSON and HTTP contracts. The receiver uses Smithy4s http4s routes and ScalikeJDBC transactions.
- **Before MS04–05** — Decide whether pending transactions retain their original policy version and whether to use shared polling or per-policy Cats Effect fibers. Compare timing accuracy and database load.
- **Before MS13** — Choose AWS compute and Kafka hosting and define which resources customers can supply.

## Milestone history

Append an entry for each meaningful change. Include the milestone ID, what changed, checks and results, remaining gaps and next action. Keep IDs stable. Update the current milestone above and the linked feature rows together. Mark a milestone complete only after its acceptance scenarios pass.

### MS01 · Baseline review

The repository contains a receiver, a local billing policy, Flyway migrations and two Cucumber scenarios. The scenarios cover terminal success and a conflicting payload. No acceptance result has been recorded. First check the Compose build with the current local sbt settings.

### MS01 · Complete · 2026-12-25

Docker Compose created a fresh `retryagain-ms01_data` volume. Flyway applied V001 and V002. The first run failed before HTTP assertions because Cucumber interpreted the explicit zero-argument functions as parameters. Switched all four Scala bindings to direct step bodies. The feature file and receiver are unchanged.

`COMPOSE_PROJECT_NAME=retryagain-ms01 bash scripts/check.sh` passed twice on the same database with an API restart between runs. Each run passed 2 scenarios and 5 steps. Health returned OK, Flyway reported no pending migrations and PostgreSQL contained two SUCCESS/RESOLVED and two FAILED/PENDING records. This covers terminal success and changed-payload conflict. MS02 will exercise the remaining contract cases.

### MS01 · Repository layout verification · 2026-12-25

Integrated the layout from `9f40b0b` and retained the local sbt 2.1.4 setting and Cucumber fix. From `scala-services/`, `sbt receiver/Test/compile` compiled production and test sources on Java 27. From the repository root, `COMPOSE_PROJECT_NAME=retryagain-layout bash scripts/check.sh` passed on a fresh volume and after recreating both containers with that volume. Both runs passed 2 scenarios and 5 steps on Docker Java 21. Flyway reported the schema up to date on restart. The database held two resolved and two pending records. MS02 still needs contract and concurrency coverage.

### MS02 · Smithy4s contract and module foundation · 2026-12-25

Created all 11 sbt subprojects. The receiver implements the generated error-aware API. The local ZIO HTTP adapter reads generated endpoint and error metadata. The published smithy4s-zio-http 0.0.10 POM refers to smithy4s-zio-shared_3 0.0.10, which could not be resolved on Maven Central. Revisit the adapter when evaluating new bindings. For distribution review, record [Smithy4s TOST-1.0](https://disneystreaming.github.io/TOST-1.0.txt) and review all transitive dependencies before release.

Clean native Test/compile passed with Scala 3.3.9, sbt 2.1.4 and Java 27. Docker Java 21 passed 17 scenarios and 24 steps, including a repeat after recreating both containers on the same volume. Verified unchanged Flyway scripts, original-field duplicate detection, error payloads, payload-free success, request size enforcement and the execution JSON round trip. Checked the API export for response codes and media types. No live Kafka test was performed. Scope isolation, races and explicit resolved replay after restart remain open.

### MS02A · Complete · 2026-12-25

Migrated the receiver to Cats Effect 3.7.1, Smithy4s 0.19.14 and http4s Ember 0.23.39. The RegistryDefault trait follows the [Scala Techion DI template](https://github.com/saadkhantechion/scala-techion/blob/main/di-template/README.md). Resource owns HikariCP and Ember. Application queries use ScalikeJDBC 4.3.5 local transactions. Flyway SQL is unchanged. Native-packager 1.13.0 builds the receiver and acceptance images locally with distinct launcher names.

The in-memory generated client exercised health, registration, typed payload conflict and the one MiB limit with an overridden repository. The original 17 Cucumber scenarios and 24 steps passed after migration and after a clean rebuild and container recreation. A manual replay of the original failure returned 200 RESOLVED after restart. Verified plain text by default and JSON with an explicit Accept header. Regenerated the OpenAPI export. MS02 remains open for isolation and race tests.

### MS02 · Module build layout

All 11 modules own their build.sbt settings. The root retains the Scala version, root aggregation, publication skip and dependency graph. A clean build, RegistryCheck, both native-packager images and all 17 scenarios (24 steps) passed. Continue with service and group isolation.

### MS02 · Concrete Cats Effect signatures

Removed F[_] from the scheduler, executor, messaging and management interfaces and abstract classes. All four modules compiled. RegistryCheck, both image builds and 17 Cucumber scenarios (24 steps) passed. Worker implementations and live Kafka delivery remain planned.

### MS02 · Trait layout

Separated interfaces and implementations into individually named files. A clean build passed RegistryCheck, both image builds and 17 scenarios (24 steps).

### MS03 · Registration foundation

Added Smithy registration and lookup operations, a management registry and ScalikeJDBC persistence. Each service/group has one callback. Initial destination rules require an operator-approved HTTPS URI without credentials, query or fragment. Recheck destination authorization before callback delivery. V003 leaves existing policies untouched. Registration can attach a callback to an existing policy only when the delay matches.

Management and receiver compiled. Applied V001, local V002 and V003 directly to disposable PostgreSQL 16 and confirmed the seeded policy remained. Management routes are unmounted. Runtime integration and acceptance checks remain open. No Cucumber scenarios were added or run.

### MS03 · Separate callback configuration from retry policies

The console will manage callbacks and policies independently. The HTTP-only registration prototype needs revision. See [target design](docs/CALLBACKS_AND_POLICIES.md). No runtime changes or Cucumber work in this planning step.

### MS03 and MS04 · PostgreSQL configuration foundation

Separated [callbacks and policies](docs/CALLBACKS_AND_POLICIES.md) using generated Smithy unions for JSONB and indexed relational keys. Management and receiver compiled. A disposable PostgreSQL 16 check applied V001–V004 with a legacy registration, verified all three endpoint variants and both interval types, shared callback IDs and duplicate rejection. No Cucumber work. Authentication, hosting, delivery, console and policy history remain pending.

### MS03 · Single pre-release baseline

V001 now contains the complete schema and conditional demo fixture. Earlier V002–V004 entries describe superseded builds. Verified one successful Flyway entry after installation and restart, and zero seeded policies with demo SQL disabled. Existing volumes were preserved. Cucumber remains paused.

### MS03 · Transaction timestamps

RA-002 uses occurred_at for the current status. Verified first success time, unchanged revision on duplicate success and failure replay, and original failure time retained in JSONB on fresh PostgreSQL.

### MS03 · Synthetic primary keys

V001 now generates bigint identity keys for policies, transactions and retry_management. Scoped business keys remain unique and continue to support foreign keys. Verified all three identities and registration, replay and success on fresh PostgreSQL.

### MS03 · HTTP callback creation

The Smithy4s management service accepts POST /management/callbacks with JSON version 1.0 in Content-Type. Callback.feature passed 1 scenario and 13 steps against an isolated PostgreSQL database. The generic table checks cover row count, name, lowercase callback type and nested endpoint URL. Separate HTTP checks returned 415 for missing version, version 2.0 and text/plain. Other suites remain paused.

### MS03 · JUnit Cucumber runner

Moved acceptance code to src/test and replaced direct Cucumber CLI use with the JUnit 4 CucumberTestRunner. Verified two uncached callback runs and HTML output. Verified standalone PostgreSQL readiness with compose.postgres.yaml. Other suites remain paused.

### MS03 · PostgreSQL-only functional tests

The JUnit runner owns the management HTTP server. Verified the callback scenario through scala-services/build.sh and cleanup after success and simulated sbt failure with exit status 42. Only PostgreSQL runs in the functional test Compose stack.

### MS03 · Direct management route tests

Replaced the JUnit HTTP server and network client with direct http4s route invocation in the When step. The callback scenario passed via scala-services/build.sh with PostgreSQL persistence checks and cleanup.

### MS03–04 · Shared callback and policy CRUD

Split management Smithy contracts by entity. Management adapters delegate to common services and repositories. Compiled common, management and acceptance tests. A temporary direct-route PostgreSQL check passed all eight operations, repeated PUT, scope mismatch and callback deletion conflict. The existing JUnit callback feature passed via build.sh. Policy history remains pending.

### MS03 · Standalone database migrations

The migrator image runs Flyway once and exits. Receiver and management depend on successful completion in Compose. Verified fresh and repeat migration, rejection of an invalid checksum before either service started, successful application startup on a fresh volume, and the isolated JUnit callback suite. The future ECS deployment should run the job before rollout with separate migration credentials.
