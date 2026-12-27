# RetryAgain milestones

**Current milestone — MS21 · Live AWS OnPrem deployment · High priority**

**Next action —** Resolve the AWS free-plan RDS limit before retrying [MS21.3](cdk/onprem/MS21.md). Preserve the independent database requirement. Only the CDK toolkit remains deployed.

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
| MS13–15 | Separate prerequisite and runtime apps for SaaS platform, SaaS tenant and OnPrem in `cdk/`. Package the existing migrator as a separate customer upgrade task. |

See the [module guide](README.md#scala-modules) for the current implementation boundaries.

## Local recovery loop

| ID | Status | Deliverable | Acceptance criteria |
| --- | --- | --- | --- |
| MS01 | Complete | Local receiver baseline · RA-001–003 | A fresh Compose stack migrates and becomes healthy. Both existing Cucumber scenarios pass twice against the same database. |
| MS02 | Paused | Transaction contract · RA-001–003 | Test exact duplicates, changed payloads, unknown success, malformed input, concurrent failure and success, and the same UUID across service and group boundaries. Resolved state survives restart. |
| MS02A | Complete | Cats Effect migration · RA-003, RA-011, RA-012 | All 17 original scenarios pass. Verify generated client and routes through a registry override and build both local images via sbt-native-packager. |
| MS03 | In progress | Callback configuration · RA-004 | Create and retrieve HTTP, Kinesis and Kafka callbacks independently of policies. Reject invalid destination configurations. |
| MS04 | In progress | Versioned retry policies · RA-004 | Bind a service/group to an existing callback by ID. Reject missing references. Verify retry counts, fixed and backoff delays and expiry with a controlled clock. Test how edits affect pending work under the agreed versioning rule. |
| MS05 | Complete | Due work and scheduling · RA-005 | Two workers claim each eligible attempt once. Expired leases recover after a crash. Future, paused and resolved work stays idle. |
| MS05.1 | Complete | Retry states and deadlines | Distinguish expiry and exhaustion, preserve terminal success, reject non-positive TTL. |
| MS05.2 | Complete | Retry storage and registration | Persist policy identity, limits, deadlines, lease fields and timestamps. Verify scoped, bounded closure, revision and late success. |
| MS05.3 | Complete | Eligibility and delay calculation | Verify fixed and capped backoff, due and expiry boundaries and completion-based delays. |
| MS05.4 | Complete | Policy loading | Load only assigned active policies and resolve version selection. |
| MS05.5 | Complete | Atomic claims and recovery | Verify competing workers, bounded batches, fencing and expired leases. Enable durable dispatch with MS06. |
| MS05.6 | Complete | Scheduler lifecycle | Implement start, stop and polling. |
| MS05.7 | Complete | Concurrency and regression tests | Extend per-milestone Cucumber tests with competing workers, restarts and paused scopes. |
| MS06 | Complete | Transactional outbox and Kafka · RA-005–006 | Start Kafka in Compose. Publish the committed outbox records. Recover publication after a broker outage and tolerate a crash after publishing. |
| MS07 | Complete | Callback execution and history · RA-006 | Dispatch via HTTP POST, Kinesis or customer Kafka after checking scope, revision and status. Reject duplicate or stale attempts. Record outcome and timing. Release database connections before HTTP calls or waits. |
| MS08 | Complete | End-to-end recovery · RA-006 | A synthetic service fails, receives a callback and reports SUCCESS. HTTP 2xx alone never resolves it. Test success before dispatch, during delivery and after restart, plus timeout, exhaustion and expiry. |

**MS08 recovery demo** — Run [make recovery-demo](README.md#recovery-demo) from the project root to inspect attempt history and verify replay.

## Operator MVP

| ID | Status | Deliverable | Acceptance criteria |
| --- | --- | --- | --- |
| MS09 | Complete | Access controls and data protection · RA-008 | Authenticate senders and operators, enforce service boundaries, protect callback credentials, redact payloads in logs and test retention rules. |
| MS10 | Complete | Recovery operations · RA-009 | Search by scoped transaction or correlation ID, inspect attempts, pause and resume a group and manually replay eligible failures. Record actor and reason. Reject replay after success. |
| MS11 | Complete | Management console · RA-009 | From the dashboard, inspect backlog and exhausted work, trace one transaction, configure all three callback types, select callbacks in retry policies and perform authorized recovery actions. Verify denied actions. |

## Customer-managed release

| ID | Status | Deliverable | Acceptance criteria |
| --- | --- | --- | --- |
| MS12 | Complete | [Operational readiness](docs/operational-readiness.md) · RA-010 | Demonstrate lag, callback failures and exhaustion in metrics and alerts. Run a repeatable load and restart exercise and publish measured results and recovery instructions. |
| MS12A | Local verified, external validation pending | [API client management](docs/authentication.md) · RA-013 | Provision and rotate clients, audit access, verify issuer key rotation, denial across services and successful renewal across policies. Support customer-owned identity providers. |
| MS12B | Complete | [Platform schema and tenant registry](docs/multi-tenancy.md) · RA-014 | Register and manage tenants with unique subdomains, stable schema names, separate platform permissions and active lookup. |
| MS12C | Complete | [Tenant database access and migrations](docs/multi-tenancy.md#ms12c-provisioning) · RA-014 | Provision and migrate tenant schemas, verify rollback and connection isolation. |
| MS12D | Complete | Tenant-aware authentication · RA-014 | Verify tenant claims, hostnames, service grants and suspension. |
| MS12E | Complete | [Tenant scheduler and delivery](docs/multi-tenancy.md#ms12e-scheduling-and-delivery) · RA-014 | Verify independent scheduler ownership, policy assignments, leases, failover and tenant-aware Kafka execution. |
| MS12F | Implemented · UI review pending | [Platform onboarding console](docs/CONSOLE.md#platform-dashboard) · RA-014 | Manage tenant registration and lifecycle in the console. |
| MS12F.1 | Complete | [Separate platform applications](docs/CONSOLE.md#independent-deployments) · RA-014 | Deploy the platform API and console independently of tenant operations. |
| MS12G | Complete | [Isolation and recovery](docs/multi-tenancy.md#ms12g-restart-and-replay) · RA-014 | Verify end-to-end isolation with duplicate business identifiers and worker restarts. |
| MS13 | Complete · locally verified | [CDK prerequisite stack](cdk/README.md) · RA-007 | Synthesize and validate customer-owned networking, PostgreSQL, Kafka, secrets and runtime permissions. Document existing-resource inputs, costs and data retention on teardown. |
| MS13.1 | Complete · locally verified | [CDK separation](cdk/README.md) · RA-007 | Validate six independent apps, JSON resource settings, account checks and Parameter Store boundaries across dev and prod. |
| MS13.3 | Locally verified · AWS pending | [Kafka on EC2](cdk/kafka.md) · RA-007 | Verify private connectivity, authentication, broker replacement, recovery and teardown for AWS development and production. |
| MS14 | Locally verified · AWS pending | [Runtime deployment](cdk/runtime.md) · RA-007 | Publish immutable images, deploy the consoles and Fargate services, and run Flyway independently. Verify MS08 recovery, health, logs, scaling and rollback in an approved AWS account. |
| MS14.1 | Synthesized · AWS pending | CDK CloudWatch dashboards · RA-007 | Provision separate dashboards for SaaS platform, SaaS tenant and OnPrem via CDK. Verify CPU, memory, requests, 5xx responses, p95 latency and target health with live traffic. |
| MS15 | Local candidate verified · release review pending | [Distribution and upgrades](distribution/README.md) · RA-007 | Verify fresh install, skipped-release migration, backup and restore. Check redistribution licenses, versioned artifacts and customer instructions for Compose and AWS. |
| MS16 | Complete · locally verified | [Tenant archive jobs](docs/ACCESS_AND_RETENTION.md#tenant-archive-jobs) · RA-015 | Let tenant administrators run an archive job immediately or schedule recurring runs in tenant-console. Verify tenant isolation, age selection and safe retries. |
| MS17 | Locally verified | Configuration history · RA-016 | Preserve retry settings and inspect callback and policy revisions. |
| MS18 | Locally verified | Tenant roles · RA-017 | Manage viewer, operator and administrator access per tenant. |
| MS19 | Locally verified · live sign-in pending | Cognito console login · RA-018 | Use separate tenant and platform clients while preserving manual mode. |
| MS21 | High · Live verification pending | [Live AWS OnPrem deployment](cdk/onprem/MS21.md) · RA-019 | Prove an independent customer installation, retry lifecycle, recovery and teardown. |
| MS21.1 | Locally verified | [OnPrem ingress](cdk/onprem/MS21.md) · RA-020 | CloudFront with WAF, internal and public ALBs, generated console URL and optional Cognito client. |
| MS21.2 | Bootstrap live · profiles verified | [OnPrem pilot configuration](cdk/onprem/MS21.md) · RA-021 | Isolated toolkit, private profiles, Cognito MFA and service-bound machine tokens. |
| MS21.3 | Blocked · rollback verified | [OnPrem prerequisites](cdk/onprem/MS21.md) · RA-022 | Deploy and verify isolated networking, RDS, Kafka and ECR. |

## Later candidates

Custom retry sequences, business calendars, manual-only policies, quarantine workflows, escalation rules and recovery reports. Prioritize these after the operator MVP.

## Decisions and open questions

- **Decided** — Kafka carries execution requests. PostgreSQL holds transaction state and retry eligibility. Consumers must handle redelivery. A stable business identifier protects against duplicate effects if a worker crashes during a callback.
- **During MS03** — Agree on callback schema, destination restrictions and authentication. Use Smithy4s for JSON and HTTP contracts. The receiver uses Smithy4s http4s routes and ScalikeJDBC transactions.
- **Before MS04–05** — Decide whether pending transactions retain their original policy version and whether to use shared polling or per-policy Cats Effect fibers. Compare timing accuracy and database load.
- **Decided** — Use ECS Fargate for services and the migration task. Create the VPC, PostgreSQL and Kafka infrastructure by default and support independent imports. See the [EC2 Kafka decision](cdk/README.md#kafka-hosting).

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

### MS03 · List callbacks

Added GET /management/callbacks through Smithy, management and common. All seven callback cases passed, including JSONPath checks for both inserted records.

### MS04 · Policy management scenarios

Added GET /management/policies and six Policy.feature scenarios covering fixed and backoff creation, scoped lookup, update, deletion and listing. JUnit passed all 13 management cases with isolated PostgreSQL. Policy history remains pending.

### Receiver · Transaction registration

Moved failed transaction services and repositories to common. POST /transactions requires the versioned JSON Content-Type. Verified receiver registration through in-memory http4s, a single persisted transaction and the original payload. All 14 functional cases passed.

### Receiver · Opaque payload storage

Updated V001 to store the payload as text and expose envelope fields as columns. Verified native JSON, XML, text, Base64, replay and invalid metadata rejection. All 18 functional cases passed.

### MS05 · Scheduler configuration

Verified scheduler CRUD and atomic policy replacement in nine Scheduler.feature scenarios. Control operations have Smithy contracts only. Worker execution, leases and publishing remain pending.

### MS05.1–MS05.2 · Retry lifecycle and persistence

See [scheduler design and diagrams](docs/scheduler.md). V001 records the retry limit and optional deadline at registration. A bounded operation closes ineligible rows for an assigned scheduler. JUnit passed 41 cases including 13 lifecycle examples. Formatting checks passed. Dispatch and worker execution remain pending.

### MS05.3–MS05.7 · Polling and durable claims

JUnit passed 73 sequential scenarios. RetryTiming covers fixed and capped intervals. SchedulerPolling covers bounded claims, competing workers, assignment, snapshots, pause, deadlines and abandoned leases. Scheduler covers persisted start and stop. A separate Compose smoke test ran the packaged worker against a fresh V001 database. Restarting it left one queued revision and one outbox entry. MS06 publication and MS07 delivery remain pending.


### MS06 · Transactional outbox and Kafka

The scheduler publishes committed references through an independent relay. Nine Outbox.feature examples cover competing publishers, broker failure, recovery with stable IDs, skipped references and reservation fencing. JUnit passed 82 scenarios. A live Compose check stopped Kafka, observed a failed publication, restarted the broker and matched the consumed execution UUID to PostgreSQL. Formatting checks passed. The executor must tolerate at-least-once delivery.


### MS07 · Callback execution and attempt history

The executor consumes internal Kafka references and records delivery history in retry_attempts. V001 includes the history schema. Executor.feature added 23 cases, with 105 passing through the sequential JUnit suite. The Docker check verified HTTP POST, a separate Kafka callback topic and the AWS SDK against a local Kinesis endpoint. Live AWS credentials, role assumption and secured customer Kafka clusters were outside this check. Formatting and compilation passed.


### MS08 · End-to-end recovery

Verified five synthetic failures through the packaged management API, receiver, scheduler, Kafka, executor and billing client. SUCCESS before dispatch suppressed delivery. SUCCESS during a callback survived completion. HTTP 200 alone left a transaction exhausted until the application reported SUCCESS after restart. Timeout exhausted the retry budget and expiry prevented delivery. A fresh consumer group committed all four references with zero lag. The three callback invocations and three history rows were unchanged after replay.

The sequential JUnit suite passed 110 cases including six Recovery.feature examples. The in-flight acknowledgment scenario now invokes the receiver route instead of simulating success with SQL. Formatting checks passed. The separate Compose check uses disposable volumes and leaves the PostgreSQL-only functional test stack unchanged.


### MS09 · Access controls and data protection

See [configuration, privileges and retention](docs/ACCESS_AND_RETENTION.md). Verified signed sender and operator access, wrong-service rejection, HTTP credential safeguards and opt-in resolved payload redaction. The registry check, formatting checks and 143 sequential Cucumber cases passed, including 33 new cases. The authenticated recovery demo denied anonymous and sender access to management, completed replay and found no synthetic payload or bearer tokens in the four application logs. Tests used local signing keys. External identity provider integration and automatic key rotation remain deployment concerns.


### MS10 · Recovery operations

The [operator API](docs/RECOVERY_OPERATIONS.md) provides scoped UUID and correlation lookup, chronological attempts, pause, resume, revision-checked replay and an audit trail. V001 adds policy pause state, a correlation index and recovery_audit. JUnit passed 166 scenarios, including 23 RecoveryOperations examples. Two concurrent replay requests yielded one 202, one 409 and one audit row. Formatting and module compilation passed. The packaged operator demo recovered a timed-out transaction on its second attempt, verified all three operator actions and rejected replay after SUCCESS.


### MS11 · Management console

The React and TypeScript [console](docs/CONSOLE.md) uses authenticated management routes through a same-origin proxy. The dashboard adds service and group filtering, exact transaction or correlation lookup, state totals and pagination. The console also provides attempt and audit history, replay and pause controls, three callback destination editors, policy configuration and scheduler management.

The sequential JUnit suite passed 175 cases, including nine dashboard API examples. No Cucumber UI suite was added. A disposable Chrome smoke check verified sender denial, operator sign-in, trace and replay, callback and policy creation, scheduler start and sign-out. TypeScript, production bundling, Scala formatting and compilation passed. Browser acceptance remains manual.

### MS11 · Local sender tokens

The local SaaS console generates short-lived submit-only tokens for the service in the request. A disposable browser check submitted BillingService with HTTP 202. The issuer rejected anonymous and sender credentials, and returned 404 in external mode. TypeScript and production bundling passed.

### MS12 · Operational readiness

Added authenticated management metrics, threshold checks and a [recovery runbook with measurements](docs/operational-readiness.md). The JUnit runner passed 177 scenarios, including two new metrics examples. Smithy, common and management compiled. Formatting checks passed for common and management. The readiness demo accepted 100 concurrent workload requests with eight workers, raised all three alerts and drained the backlog in four seconds including restart. MS12A records the planned production client lifecycle separately from local issuance.

### MS12A · API client management

Added a Smithy management API, separate retryagain.clients permission, local OAuth client credentials and console controls for registration, rotation with overlap, old-secret retirement, disabling, enabling and administration history. Local registrations persist in the issuer volume. Both APIs accept a configured JWKS endpoint or a pinned public key. Customer-owned identity providers administer clients outside RetryAgain. No external provider was contacted or provisioned.

All 182 JUnit Cucumber scenarios passed. Smithy, common, management, receiver and the TypeScript production build passed. The disposable browser check verified registration, one-time secret display and dismissal, audit history and a generated test token returning HTTP 202. The isolated make clients-demo run verified two groups, cross-service denial, sender denial on management, stale revisions, secret overlap and retirement, disabling and enabling, renewal, JWKS rotation with overlap, actor history and omission of secrets from list results.

### MS12A · Generate a token from a registered application

Local demo administrators can open Submit failure from a client row with a short-lived sender token. The issuer uses the registered service and records GENERATE_TOKEN. The console build passed. A disposable browser check verified the client ID, matching policy selection with another service present, HTTP 202 submission, audit visibility and disabled-client denial in both the table and the issuer.

### MS12B · Platform registry

The platform schema has its own Flyway V001 history. The tenant API requires retryagain.platform and keeps tenant identity independent of mutable names. The sequential JUnit suite passed 217 cases, including 35 Tenant.feature cases. Tests cover simultaneous registration, lifecycle rules, active lookup, stable schema names and access boundaries. Packaged management passed platform registration, listing and operator denial. A repeat migration preserved the registration. Formatting checks passed. Business traffic remains on the public schema pending MS12C and MS12D.

### MS12C · Schema provisioning and database isolation

Standalone Flyway provisions one business schema and history per registered UUID. Activation requires a completed migration. Business repositories receive an immutable registry tenant binding and use transaction-local search paths on shared pools. Existing public data is preserved separately. Production processes still use one configured tenant until authenticated routing and tenant-aware messaging are implemented.

The sequential JUnit run passed 232 scenarios including 14 TenantIsolation.feature examples. Coverage includes the default tenant, callback reads and mutations, duplicate policy and transaction identifiers, independent scheduler state, suspended or missing tenants, repeat migration and one-backend commit and rollback checks. Module compilation and formatting passed. A disposable packaged stack rejected early activation, provisioned and activated a second tenant and registered a default callback. The recovery demo replayed four Kafka references without extra delivery.

### MS12D · Tenant-aware authentication

Management and receiver requests now bind signed tenant UUIDs to active registry entries and either the configured tenant or a matching hostname. Platform administration uses separate credentials. The sequential JUnit run passed all 262 Cucumber scenarios, including 30 TenantAuthentication.feature cases. Formatting checks and make clients-demo passed. A disposable shared-domain Compose stack verified matching and mismatched hosts through the console proxy for management, platform and receiver requests. Worker isolation remains in MS12E.

### MS12E · Tenant scheduler and delivery

Scheduler replicas discover active tenants on each pass. Policy ownership, retry leases, retention, publication and executor claims stay in the selected schema. Kafka references, partition keys and callback idempotency keys include the tenant UUID. Reactivation reopens current queued publications.

The clean sequential JUnit suite passed 282 scenarios including 20 TenantDelivery.feature examples. Module compilation, formatting and make recovery-demo passed. In a separate disposable Compose run, two scheduler replicas, Kafka and one executor recorded one successful HTTP delivery per tenant for two schemas with identical business identifiers. Shared Kinesis and Kafka callback credentials still need live provider verification. Drain older references before switching worker versions.

### MS12F · Platform onboarding console

The platform dashboard supports registration, search, status filters, editing, migration readiness, activation, suspension, reactivation and pending cancellation. The detail endpoint uses the same Flyway check as activation. Provisioning remains a standalone job.

TypeScript and Vite builds passed. The packaged management API passed a disposable shared-domain check through the console proxy. The check covered operator denial, duplicate prevention, editing, migration readiness before and after provisioning, blocked early activation, activation, suspension, reactivation, protected active registrations and pending cancellation. The browser workflow is reserved for manual review. No console Cucumber tests were added.

### MS12F.1 · Platform separation

The independent tenant-console and platform-console builds passed. The new platform module owns /platform/tenants. The management service no longer exposes registry routes. Separate in-memory service registries and HTTP exchanges passed 286 sequential JUnit Cucumber cases including route isolation and provisioning readiness. A temporary SaaS stack passed registration through reactivation and pending cancellation. Tenant operations continued after both platform containers stopped. A fresh dedicated stack served the dashboard API with no platform applications. Browser review remains manual. Next is MS12G worker restart and replay isolation.

### MS12G · Tenant isolation and recovery

The sequential JUnit run passed 293 scenarios, including 27 TenantDelivery.feature examples. Seven new cases cover interrupted publication, partial completion in either tenant, replay after completion, success while offline, lease recovery and cross-tenant completion fencing.

The packaged tenant-recovery-demo passed with two tenant schemas sharing business identifiers. Both Kafka groups consumed four references with zero lag. The one resolution before execution suppressed only its own callback. Three correctly routed deliveries and their attempt counts remained unchanged after replay.

MS16 records the tenant-console archive request for immediate and scheduled runs. MS13 is next.

### MS13 · CDK prerequisite stack

Implemented the TypeScript prerequisite project with optional customer VPC, database and broker inputs, private EC2 nodes and dedicated encrypted data volumes, PostgreSQL 16, ECR repositories, role-specific Secrets Manager references, logs and separate Fargate execution and task roles. The optional SaaS platform has its own database login secret. The runtime contract and teardown instructions are documented.

All 18 local CDK tests passed including all 16 stage and resource combinations. Clean Docker Node builds synthesized development, production and the customer resource example. No resources were deployed. Account-level connectivity, database grants and live IAM validation remain open. MS13.3 installs and validates Kafka on the provisioned hosts. MS14 deploys Fargate services and migrations.

### MS13.1 · CDK separation and JSON configuration

The SaaS platform, SaaS tenant and OnPrem each have prerequisite and runtime entry points. `make cdk-test` passed all 26 tests. CDK synthesized all 12 dev and prod combinations without AWS lookups. Root Make targets also synthesized the production platform runtime and the OnPrem imported-resource example. No AWS deployment was performed.

### MS13.3 · Kafka on EC2

Added private KRaft bootstrap, persistent volume identity checks, SASL_SSL, worker logins, topic and group ACLs, CloudWatch readiness and an [operations runbook](cdk/kafka.md). The broker certificate is shared across the cluster and needs manual rotation. Imported broker logins require the ca field.

All 29 CDK tests passed and 12 application profiles synthesized offline. Four messaging JUnit tests passed and messaging, scheduler and executor compiled. `make kafka-test` passed both disposable Docker topologies with a local secrets substitute. The single broker recovered acknowledged records after restart. Three brokers accepted a write with one offline, restored full ISR and returned both records in order after replacement. Both runs rejected invalid credentials, unauthorized writes and mismatched storage identities.

No AWS resources were deployed. Actual EC2 startup, Secrets Manager permissions, private connectivity from tasks, EBS reattachment, CloudWatch alarms and teardown require a live account. These remain MS13.3 acceptance work.

### MS14 and MS14.1 · Runtime deployment and dashboards

The three runtime apps provision host-filtered HTTPS routes, Route 53 aliases, private Fargate tasks, versioned console assets and CloudWatch dashboards. Added guarded ECR publication and independent Flyway execution commands. The default SaaS profiles use public ingress. OnPrem uses an internal ALB. Sample services remain paused.

All 33 CDK tests passed. All 12 app and environment combinations synthesized without AWS lookups using both compiled console builds. Native packaging and the local MS08 recovery demo passed after refreshing stale Scala build outputs. Replay consumed four records without another callback. Verified trust bundle placement in a staged native package. No AWS changes were made. Complete MS13.3 live checks before testing ECR, ECS, RDS migration, routing, dashboard metrics, scaling and rollback in an approved account.

### MS15 · Distribution and upgrades

Built internal candidate `0.1.0-dev.1` with five generated sbt-native-packager build contexts, compiled tenant console, OnPrem CDK, Compose management scripts, license notices and a 127-component application SBOM. The archive and all packaged files passed SHA-256 verification. Reusing the same release version was refused. No external publication or AWS deployment occurred.

All 33 CDK tests passed and the extracted OnPrem runtime synthesized. The packaged Compose test migrated a fresh PostgreSQL database, added a second tenant, refused maintenance while writers ran, verified an authenticated callback read and restored the database into a fresh target. The first corruption rehearsal exposed an ineffective shell guard. Explicit checksum failure now prevents database creation and existing targets are refused. A repeat authenticated read succeeded after switching databases. Disposable containers and volumes were removed.

Both platform and tenant V001 baselines remain intact. Temporary V002 and V003 migrations ran together in order on the registry and both tenant schemas. A repeat execution left the data unchanged. Real historical compatibility is pending the first production freeze. Review product licensing, notices, Jakarta Transaction source obligations and final container inventories before distribution. Live AWS recovery remains unverified.

### MS16 · Tenant archive jobs

The management service runs manual and recurring archive jobs in bounded tenant transactions. The tenant console previews age-based selection and shows schedule, progress, counts and failures. Completed attempts and published execution references move to tenant-local PostgreSQL archive tables. Recovery history stays readable and payload redaction remains independent. V001 includes the new tables.

The JUnit Cucumber suite passed 322 scenarios, including 29 archive cases with one When each. Tests cover permissions, tenant separation, age boundaries, live work exclusions, concurrent requests and workers, interruption, failed batch rollback, safe retry, history and redaction. The packaged management service completed authenticated manual and scheduled jobs with the restricted application login against a fresh disposable database. Tenant-console production build passed. UI acceptance is reserved for manual review.

### MS17–19 · Configuration history, tenant roles and console login

MS17 records callback and policy revisions in the tenant V001 baseline and retains registration snapshots for pending transactions. MS18 adds tenant-local membership and per-request permission checks. MS19 supports an existing Cognito pool through runtime JSON and shared PKCE login in both consoles. Local manual and sender-token flows remain available.

All 352 sequential JUnit Cucumber scenarios, 34 CDK tests and three simulated browser authentication tests passed. Both consoles built. No AWS resources were deployed. Real Cognito sign-in, logout and manual UI review remain open. Existing development databases need a fresh baseline or an explicit upgrade plan before adopting the revised V001.

### MS21 · Enterprise pilot first

Both sample development stacks synthesized offline. The four ECS services have zero desired tasks before migration. All 35 CDK tests passed. Read-only discovery subsequently confirmed the selected profile in us-east-1. No resources were created.

### MS21.1 · Domain-independent OnPrem ingress

The pilot uses CloudFront with an AWS hostname, HTTPS, IPv4 WAF allowlisting and an internal ALB. Direct internal HTTPS remains the enterprise default. The optional regional Cognito client uses ConsoleUrl for both redirects. All 40 CDK tests passed. No AWS deployment was performed.

### MS21.2 · Pilot preparation and AWS bootstrap

RetryAgain-CDKToolkit reached CREATE_COMPLETE in us-east-1 with qualifier raonprem1 and version 34. Its execution role has AdministratorAccess. No external accounts were trusted. Both private profiles passed preflight and synthesis using that qualifier. The prerequisite template contains 118 resources and the runtime contains 54, including the dedicated Cognito pool and clients. All four ECS services start at zero desired tasks. The pilot stacks remain undeployed.

All 41 CDK tests and 357 JUnit Cucumber scenarios passed. Real Cognito login, MFA, machine token claims, WAF and the end-to-end retry workflow require live acceptance.

### MS21.3 · Prerequisite deployment attempt

RDS rejected the dedicated PostgreSQL instance with ServiceLimitExceeded under the AWS free account plan. CloudFormation reached ROLLBACK_COMPLETE for RetryAgain-onprem-prerequisite-dev. All listed resources reached DELETE_COMPLETE, the pilot VPC was absent and RetryAgain-CDKToolkit remained CREATE_COMPLETE. No runtime was deployed. Confirm the account plan and database capacity before retrying.
