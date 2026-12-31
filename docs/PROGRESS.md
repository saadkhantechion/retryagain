# RetryAgain milestones

**Current milestone — MS35 · API-first integration and documentation · verified locally**

**Next action —** Prioritize operational improvements in [#10](https://github.com/saadkhantechion/retryagain/issues/10). Keep browser CI/CD backlogged.

**2026-12-31 · RA-038, RA-039 and RA-040 · Acceptance** — MS35 remains current. Playwright created, paused and edited the validation archive schedule. After deploying runtime images `20261231_0518_f345f90`, the full Scheduler response matched byte for byte, including the 43-hour interval, 36500-day age and modification time. A fresh MFA session confirmed the paused settings and removed the schedule. No validation operators or schedules remained. Added cutover and rollback instructions. Passed 82 default, 13 archive and 26 purge scenarios through the JUnit runner, including concurrent delivery, replay, active-job exclusion, pending publication, incomplete callback and re-archiving prevention. All 41 CDK tests, TypeScript checks and 67 API contract comparisons passed.

**2026-12-31 · RA-039 and RA-040 · Timed AWS purge** — MS35 remains current. Verified an empty validation database before inserting one disposable invoice. Fresh archive preview had zero purge candidates. Backdated only the archive marker to 181 days. Playwright verified one candidate and enabled the 180-day weekly policy. Moved the first occurrence to 05:05 UTC with a six-minute window, retaining the generated target and weekly rate. Lambda request `8b6b35e2-7cf9-4275-a022-db588c4af6a6` started at 05:05:13 UTC. Scheduled run `8f880c45-bb57-33eb-81fb-fcf421baa225` matched the expected occurrence UUID. PostgreSQL confirmed the purge marker, one removed attempt and publication, SUCCESS and RESOLVED unchanged, and the restored disabled 180-day policy. Playwright confirmed zero remaining candidates. Removed the disposable invoice, temporary schedule and operator, retaining run history. Deregistered the fixture task definition and requested deletion.

**2026-12-30 · RA-038 and RA-040 · Timed AWS archive** — MS35 remains current. Provisioned a disabled, time-bounded hourly schedule on validation. Playwright verified one eligible synthetic invoice, edited the age while paused and resumed through the console. The 2026-12-31 04:42 UTC occurrence produced the expected run UUID `7bb87190-7a7a-3fe5-bfe3-08dd8721db39`. CloudWatch recorded request `266b35dd-1890-48fc-a2c5-7b215a2d159e` at 04:42:46 UTC. The browser verified scheduled completion, one transaction, one attempt, one publication and zero remaining eligible records. PostgreSQL confirmed eventbridge as actor, SUCCESS and RESOLVED retained, zero live attempts and publications and one of each archived. Removed only the scoped fixture, schedule and operator, retaining run history. Deregistered the temporary ECS task definition and requested deletion.

**2026-12-30 · RA-040 · Native Playwright** — MS35 remains current. Three Chromium tests passed on AWS validation with temporary Cognito MFA access. Verified no remaining test users or schedules. Four tests passed against an isolated local Compose project with current console, management, migrator and archive builds. The local lifecycle verified real archive and purge run counts, retained SUCCESS and RESOLVED, purge marker and deleted history. The cancellation test uses a synthetic preview. No AWS deletion was attempted in these tests. CI/CD deferred.

**2026-12-30 · RA-038 and RA-039 · Archive and purge controls** — MS35 remains current. Added global retention, preview and confirmed manual purge, independent weekly scheduling on the archive Lambda, console controls and retained-history reporting. Passed 82 default, 13 archive and 20 purge JUnit Cucumber scenarios, 41 CDK tests and documentation checks for 67 routes. Verified fresh installation and repeatable upgrade from the preceding V001 with a sentinel record. Validation migration succeeded. Authenticated AWS testing verified disabled policy edits, preview and archive schedule changes. The first manual run exposed unreadable Lambda JARs. Added explicit read permissions and allowed the release check to wait for ECS rollout completion. With working-tree images `20261231_0409_f345f90`, replayed the queued archive UUID and verified a second manual run via management while paused. Both completed with zero rows moved. Verified no temporary operators or schedules remained. Restored the disabled 180-day policy. No live purge was executed.

**2026-12-30 · RA-007 and RA-036 · Live validation** — Both stacks reached CREATE_COMPLETE with 132 foundation and 88 runtime resources. Database setup and Flyway succeeded. Four ECS services reached steady state and all three target groups were healthy. All seven image references used 20261231_0051_794bdde. Archive Lambda was active. After updating the WAF allowlist, the console, assets, login discovery and Cognito sign-in page returned 200. The unauthenticated dashboard API returned 401. All 41 CDK tests passed. MS35 remains current.

**2026-12-30 · RA-007 and RA-036 · Validation foundation rebuilt** — MS35 remains current. Runtime rollback ended in ROLLBACK_FAILED on PrivateOrigin. Normal stack deletion succeeded on retry. Destroyed and recreated validation foundation in us-east-1. All 132 resources reached CREATE_COMPLETE, including KafkaReady. Fresh EBS initialization required no manual permit. Verified three in-sync execution partitions, both AWSCURRENT client secrets, runtime Kafka preflight, both broker alarms OK, PostgreSQL available and seven ECR repositories. All 41 CDK tests passed and both stacks synthesized. CloudFront origin polling awaits live runtime deployment.

**2026-12-30 · RA-007 and RA-036 · Build changes awaiting review** — Make and Bash now coordinate ECR publication, with Docker/publish for source modules and a versioned console image. CDK provisions the additional repository and deploys the console alongside management. The latest validation deployment is foundation only and predates the console repository. No execution or AWS changes for this revision. MS35 remains current.

**2026-12-30 · RA-007, RA-036, RA-038 · Versioned runtime rollout** — MS35 remains current. Removed the prior validation stacks and deployed 129 foundation and 76 runtime resources in us-east-1. Published six immutable images as `20261230_0739_55a886d` from the working tree. Database setup and Flyway V001 exited 0 before startup. Four ECS services reached 1/1 on the selected version. The Lambda container processed a test invocation. Verified the restricted CloudFront console, assets and login (200), Cognito redirects and unauthenticated dashboard (401). No operator was created. The prior pool and uploader logs were retained. The CLI status checker failed after stack creation, then passed independently after fixing its output format. No second rollout.

All 41 CDK tests and 82 approved JUnit scenarios passed. A local PostgreSQL test repeated bootstrap and migration and verified restricted grants. The Lambda image completed a local scheduled run. The live Kafka broker required the documented one-use volume permit and a bootstrap fix for cluster IDs beginning with a hyphen. Applied the same script fix on the broker and verified the topic and local restart test. Restore the deployed bootstrap qualifier and approved CIDR before future deployments. Next, verify authenticated use and configure scheduling if required.

**2026-12-30 · RA-007 · [CDK pod deployment](https://github.com/saadkhantechion/retryagain/issues/7)** — MS35 remains current. Both validation stacks reached CREATE_COMPLETE in us-east-1. All 127 foundation and 57 runtime resources matched the synthesized logical IDs and types. The foundation wrapper exited with an error after deployment during a local edit. CloudFormation confirmed success and a fresh synthesis matched byte for byte. Verified private encrypted PostgreSQL, the new broker disk and one-time XFS initialization, three Kafka partitions, both alarms OK, internal ALB and deployed CloudFront with a single approved /32. All 39 CDK tests passed. Five services are paused. No application images, grants or migrations were deployed. Restore the existing bootstrap qualifier and approved CIDR in config.json before redeploying. Follow the [runtime rollout](../cdk/runtime.md) for application validation.

**2026-12-30 · RA-003 local startup** — Confirmed that the saved V001 predates the archive pause column. Preserved the original volumes and verified a fresh install under a separate Compose project. The Scala build passed and the demo callback returned HTTP 204 with SUCCESS. MS35 and its next action are unchanged.

[Feature tracker](FEATURE_TRACKER.md) · [Local setup](../README.md) · [Design notes](../.tmp/brainstorming.md) · [Shared design discussion](https://chatgpt.com/share/6b2e1a18-0d40-83ea-82a1-194566ac215e)

**2026-12-30 · RA-038 management integration** — Added opt-in EventBridge schedule administration and asynchronous Lambda dispatch for committed manual runs. The console supports pause and resume. The standalone worker honors paused schedules via V001. Smithy, archive, management and Cucumber modules compiled. Fresh PostgreSQL 16 and Floci 2.7.0 passed 11 scheduling and management scenarios plus two targeted failure scenarios through JUnit. All 82 default scenarios passed. OpenAPI and Postman checks verified 63 routes. The console built in a clean temporary npm install. No browser or live AWS verification. MS35 remains current. Next archive action is CDK configuration and end-to-end AWS verification.

**2026-12-30 · RA-038 archive Lambda** — Packaged the Java 21 handler from archive-service. Archive and cucumber test modules compiled and standalone staging passed. All three JUnit scenarios in ArchiveSchedule.feature passed with Floci 2.7.0 and fresh PostgreSQL 16 via `./build.sh --archive-lambda`. Scheduled delivery archived one attempt and publication with SUCCESS preserved, disabling blocked the next run for 70 seconds, and enabling a disabled schedule triggered archiving. All 82 default scenarios passed separately. MS35 remains current. Next archive work is management schedule control and manual dispatch before switching CDK from polling to Lambda. No AWS deployment.

**2026-12-30 · RA-027 and RA-038 test infrastructure** — Functional Compose runs PostgreSQL 16 and Floci 2.7.0 only. The initial runner discovered paused features and was stopped. Explicit JUnit defaults now select the five approved features. All 82 scenarios passed through build.sh, including delivery to Floci SQS. The scheduled Lambda probe passed on the same Compose definitions with a Docker socket override. A disposable local demo started the modules, Kafka, PostgreSQL and Floci. Console and Floci health checks passed. MS35 remains current. Next archive step is to test a bounded archive handler.

**2026-12-30 · RA-038 local experiment** — [Floci probe](../scala-services/floci-poc/README.md) passed on ARM64. Floci 2.7.0 scheduled a Scala 3.10.1 Java 21 Lambda every minute. PostgreSQL 17 recorded a row at 05:02:25 UTC, no additional rows for 75 seconds disabled and a second row at 05:03:43 UTC after resume. The default build discovered paused features and was stopped. With CUCUMBER_FEATURES restricted to the five approved features, all 81 scenarios passed. MS35 remains current. Next archive step is to agree on scheduling defaults and test the bounded archive handler. No AWS deployment.

**2026-12-29 · Archive planning (RA-038, RA-039)** — First release decisions are a global policy and Level 1 deletion of archived attempts and outbox rows. Keep transaction identity, resolved state, archive markers and audit history. Scope all operations by service, group and UUID. Defer policy overrides. Next archive step is to test schedule creation, edits, pause, resume and delivery to a Scala Lambda against PostgreSQL in an isolated local setup. [Floci Scheduler](https://floci.io/floci/services/scheduler/) and [Lambda](https://floci.io/floci/services/lambda/) documentation reviewed only. Cucumber integration remains undecided. Retention defaults remain open. [Issue #3](https://github.com/saadkhantechion/retryagain/issues/3) records the decision to report on retained data only, without lifetime statistics. MS35 remains current.

**2026-12-29 · Scala module maintenance** — All seven runnable modules now use the `-service` suffix and camelCase sbt IDs ending in `Service`. Each compiled and staged with its existing launcher. The five approved JUnit Cucumber features passed all 81 scenarios on fresh PostgreSQL. After removing the empty `persistence` project, the unused policy traits and the migrator’s domain and ScalikeJDBC dependencies, both affected services compiled from clean outputs and all 81 scenarios passed again. The MS35 next action is unchanged.

**2026-12-29 · Common packages** — Grouped the 62 production files into 14 packages and moved `TestAccess` to `common.access`. All affected modules compiled and the five approved JUnit Cucumber features passed on fresh PostgreSQL. Bulk operation extraction and moving `RetryTiming` to domain remain separate follow-ups.

**2026-12-29 · Shared module consolidation** — Moved callback transport, contracts, domain and messaging into `common` with unchanged package names. All seven services compiled. The messaging unit test and 81 approved scenarios passed. The MS35 next action is unchanged.

**2026-12-29 · MS16 archive worker extraction** — Moved archive jobs into `archive-service`. Management owns the authenticated archive administration routes and stores requests in PostgreSQL. The standalone worker polls the database independently with no HTTP endpoints or service-to-service calls. The scheduler owns payload retention. The affected modules compiled, 81 active scenarios and 36 CDK tests passed, and a fresh Compose deployment verified manual processing and a scheduled run with management stopped, without duplicate history. The worker scenarios were subsequently migrated to direct repository calls. No AWS deployment was performed.

**2026-12-29 · MS16 archive batch tests** — All 16 worker scenarios in `Archive.feature` passed on fresh PostgreSQL alongside the 81 existing scenarios through the JUnit runner. Given fixtures seed previously committed batches and each When calls `ArchiveBatchRepositoryDefault.tick` directly. The management and retention scenarios are preserved in `ArchiveAdministration.feature` and remain paused.

## What we are building

Applications register failed transactions. RetryAgain schedules callbacks under the policy for the originating service and transaction group. Only the application can report business success. Once it does, no later failure, queued message or operator replay may reopen that transaction. A callback already in flight can still finish, so handlers must support idempotency.

We will use Scala 3, Cats Effect, FS2, Smithy4s, http4s, ScalikeJDBC, PostgreSQL and **Kafka**. The system runs locally with Docker Compose and in the customer's AWS account with CDK. Customers own their data and infrastructure.

## Implementation layout

Use [brainstorming.md](../.tmp/brainstorming.md) as the design reference. The final directory layout in those notes supersedes the earlier proposal for `modules/` and `infra/`. Keep SDKMAN configuration at the root and Compose files and build.sh under scala-services/.

| Milestones | Where the work belongs |
| --- | --- |
| MS01–02 | `smithydef`, `receiver-service`, `common`, `migrator-service` and `cucumber-tests` implement and verify ingestion. |
| MS03–04, MS09–11 | Implement policy administration in `management` using the shared contracts and persistence layer. |
| MS05–08 | Implement scheduling and execution in `scheduler-service` and `executor-service` using `retryagain.messaging` in `common`. Schedule from metadata, send versioned references through Kafka and load payloads in the executor. |
| MS13–15 | Package the standalone migrator and the prerequisite and runtime CDK apps. |

See the [module guide](../README.md#scala-modules) for the current implementation boundaries.

## Local recovery loop

| ID | Status | Deliverable | Acceptance criteria |
| --- | --- | --- | --- |
| MS01 | Complete | Local receiver baseline · RA-001–003 | A fresh Compose stack migrates and becomes healthy. Both existing Cucumber scenarios pass twice against the same database. |
| MS02 | Complete · verified in MS28 | Transaction contract · RA-001–003 | Test exact duplicates, changed payloads, unknown success, malformed input, concurrent failure and success, and the same UUID across service and group boundaries. Resolved state survives restart. |
| MS02A | Complete | Cats Effect migration · RA-003, RA-011, RA-012 | All 17 original scenarios pass. Verify generated client and routes through a registry override and build both local images via sbt-native-packager. |
| MS03 | Locally verified · MS26 | Callback configuration · RA-004 | Create and retrieve HTTP, Kinesis and Kafka callbacks independently of policies. Reject invalid destination configurations. |
| MS04 | Locally verified · MS05, MS17 | Versioned retry policies · RA-004 | Bind a service/group to an existing callback by ID. Reject missing references. Verify retry counts, fixed and backoff delays and expiry with a controlled clock. Test how edits affect pending work under the agreed versioning rule. |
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

**MS08 recovery demo** — Run [make recovery-demo](../README.md#recovery-demo) from the project root to inspect attempt history and verify replay.

## Operator MVP

| ID | Status | Deliverable | Acceptance criteria |
| --- | --- | --- | --- |
| MS09 | Complete | Access controls and data protection · RA-008 | Authenticate senders and operators, enforce service boundaries, protect callback credentials, redact payloads in logs and test retention rules. |
| MS10 | Complete | Recovery operations · RA-009 | Search by scoped transaction or correlation ID, inspect attempts, pause and resume a group and manually replay eligible failures. Record actor and reason. Reject replay after success. |
| MS11 | Complete | Management console · RA-009 | From the dashboard, inspect backlog and exhausted work, trace one transaction, configure all four callback types, select callbacks in retry policies and perform authorized recovery actions. Verify denied actions. |

## Customer-managed release

| ID | Status | Deliverable | Acceptance criteria |
| --- | --- | --- | --- |
| MS12 | Complete | [Operational readiness](operational-readiness.md) · RA-010 | Demonstrate lag, callback failures and exhaustion in metrics and alerts. Run a repeatable load and restart exercise and publish measured results and recovery instructions. |
| MS12A | Local verified, external validation pending | [API client management](authentication.md) · RA-013 | Provision and rotate clients, audit access, verify issuer key rotation, denial across services and successful renewal across policies. Support customer-owned identity providers. |
| MS13 | Complete · locally verified | [CDK prerequisite stack](../cdk/README.md) · RA-007 | Synthesize and validate customer-owned networking, PostgreSQL, Kafka, secrets and runtime permissions. Document existing-resource inputs, costs and data retention on teardown. |
| MS13.1 | Locally verified | CDK configuration · RA-007 | Validate two independent OnPrem apps and JSON profiles. |
| MS13.3 | Locally verified · AWS pending | [Kafka on EC2](../cdk/kafka.md) · RA-007 | Verify private connectivity, authentication, broker replacement, recovery and teardown for AWS development and production. |
| MS14 | Locally verified · AWS pending | [Runtime deployment](../cdk/runtime.md) · RA-007 | Publish immutable images, deploy the consoles and Fargate services, and run Flyway independently. Verify MS08 recovery, health, logs, scaling and rollback in an approved AWS account. |
| MS14.1 | Locally verified | Dashboards · RA-007 | Verify the CloudWatch dashboard in the installed environment. |
| MS15 | Local candidate verified · release review pending | [Distribution and upgrades](../distribution/README.md) · RA-007 | Verify fresh install, skipped-release migration, backup and restore. Check redistribution licenses, versioned artifacts and customer instructions for Compose and AWS. |
| MS16 | Complete · locally verified | [Archive jobs](ACCESS_AND_RETENTION.md#archive-jobs) · RA-015 | Let administrators run an archive job immediately or schedule recurring runs in retry-console. Verify age selection and safe retries. |
| MS17 | Locally verified | Configuration history · RA-016 | Preserve retry settings and inspect callback and policy revisions. |
| MS18 | Locally verified | User roles · RA-017 | Manage viewer, operator and administrator access. |
| MS19 | Locally verified · live review pending | Cognito · RA-018 | Verify dedicated console login in a live pool. |
| MS21 | High · Live verification pending | [Live AWS OnPrem deployment](../cdk/MS21.md) · RA-019 | Prove an independent customer installation, retry lifecycle, recovery and teardown. |
| MS21.1 | Locally verified | [OnPrem ingress](../cdk/MS21.md) · RA-020 | CloudFront with WAF, internal and public ALBs, generated console URL and optional Cognito client. |
| MS21.2 | Bootstrap live · profiles verified | [OnPrem pilot configuration](../cdk/MS21.md) · RA-021 | Isolated toolkit, private profiles, Cognito MFA and service-bound machine tokens. |
| MS21.3 | Live · verified | [OnPrem prerequisites](../cdk/MS21.md) · RA-022 | Deploy and verify isolated networking, RDS, Kafka and ECR. |
| MS21.4 | Live · verified | [Application runtime](../cdk/MS21.md#ms214--runtime-deployment) · RA-036 | Six Fargate services, migration, Cognito and CloudFront access. |
| MS22 | Locally verified | [Standalone installation](CONSOLE.md) · RA-023 | Run the full retry loop and inspect no-op history without external infrastructure. |
| MS23.1 | Locally verified | [Overview filters](CONSOLE.md#bulk-retry) · RA-024 | Time ranges, failure codes and attempt bounds. |
| MS23.2 | Locally verified | [Bulk preview](RECOVERY_OPERATIONS.md#bulk-retry) · RA-024 | Select rows, a page or all matches and freeze eligible revisions. |
| MS23.3 | Locally verified | [Bulk confirmation](RECOVERY_OPERATIONS.md#bulk-retry) · RA-024 | Expedite pending work, grant exhausted work one additional attempt and audit the shared reason. |
| MS23.4 | Continued in MS25.3 | Bulk operation history | Browse operations and inspect their results. |
| MS23.5 | Batching in MS25.4, expiry in MS31 | Large batches and expiry overrides | Add throttling, configurable batches and explicit expiry handling. |
| MS24.1 | Locally verified | [Kafka receiver](KAFKA_INGRESS.md) · RA-025 | Consume the existing transaction envelope with FS2 Kafka and shared registration logic. |
| MS24.2 | Locally verified | [Consumer recovery](KAFKA_INGRESS.md#failure-handling) · RA-025 | Commit after storage or DLQ acknowledgment. Bound unknown SUCCESS retries. |
| MS24.3 | Locally verified | [Topic mapping](KAFKA_INGRESS.md#topics-configuration-and-access) · RA-025 | Dedicated service topics and sender-authorized publishing. Broker ACLs are deployment configuration. |
| MS24.4 | Locally verified | [Console and Docker](KAFKA_INGRESS.md#local-walkthrough) · RA-025 | Choose synchronous HTTP or asynchronous Kafka submission. |
| MS25.1 | Locally verified · RA-026 | Asynchronous bulk requests | Operation contract, item snapshots and transactional outbox. |
| MS25.2 | Locally verified · RA-026 | Bulk retry consumer | Resume work and process batches idempotently. |
| MS25.3 | Locally verified · RA-026 | Operation history | Progress and results for MS23.4. |
| MS25.4 | Locally verified · RA-026 | Batch controls | Throttling, pause, resume and cancellation. Track expiry overrides in MS31. |
| MS25.5 | Locally verified · RA-026 | DLQ operations | Inspect rejected messages and control reprocessing. |
| MS26 | Locally verified · RA-027 | Callback destinations | Direct Kafka brokers, existing aliases and standard and FIFO SQS and SNS. |
| MS27 | Locally verified · High · RA-028 | [Callback authentication and connectivity](CALLBACK_AUTH.md) | Manage reference assignments, HTTP authentication, Kafka SASL and certificates, AWS roles and endpoint overrides, and read-only probes. |
| MS28 | Locally verified · High · RA-029 | [Transaction reliability and concurrency](../README.md#receiver-replay-and-concurrency) | Verified restart, concurrent registration and success, and identical UUIDs across service and group boundaries. |
| MS29 | Locally verified · RA-030 | [Advanced retry policies](CALLBACKS_AND_POLICIES.md#advanced-retry-policies) | Custom retry sequences, business calendars and manual-only policies. |
| MS30 | Locally verified · RA-031 | [Alerting and notifications](ALERTS.md) | Route operational alerts and escalate unresolved failures. |
| MS31 | Locally verified · RA-032 | Quarantine and manual intervention | Quarantine, controlled release and audited expiry overrides from MS25.4. |
| MS32 | Locally verified · RA-033 | Analytics and recovery reports | Report outcomes, time to recovery and retry trends. |
| MS33 | Locally verified · RA-034 | [Performance and scalability](PERFORMANCE.md) | Load-test ingestion, scheduling and bulk work before tuning batch defaults. |
| MS34 | Internal candidate verified · RA-035 | Enterprise installation and release packaging | Review distribution, upgrades, rollback and installation readiness with MS15. |
| MS35 | Locally verified · RA-037 | [API-first integration and documentation](api/README.md) | Publish both OpenAPI specs, Swagger UI, Postman, authentication and automation examples. Check for drift in CI. |

## Later candidates

See MS29–MS32 for the previously proposed policy, escalation, quarantine and reporting capabilities.

## Decisions and open questions

- **Decided** — Kafka carries execution requests. PostgreSQL holds transaction state and retry eligibility. Consumers must handle redelivery. A stable business identifier protects against duplicate effects if a worker crashes during a callback.
- **Decided** — Use Smithy unions and PostgreSQL JSONB for callback settings. MS27 adds deployment-managed credential references.
- **Decided** — Pending work retains its registered policy and callback snapshots. Schedulers use shared polling and atomic claims.
- **Decided** — Use ECS Fargate for services and the migration task. Create the VPC, PostgreSQL and Kafka infrastructure by default and support independent imports. See the [EC2 Kafka decision](../cdk/README.md#kafka-hosting).

## Milestone history

Append an entry for each meaningful change. Include the milestone ID, what changed, checks and results, remaining gaps and next action. Keep IDs stable. Update the current milestone above and the linked feature rows together. Mark a milestone complete only after its acceptance scenarios pass.

### MS01 · Baseline review

The repository contains a receiver, a local billing policy, Flyway migrations and two Cucumber scenarios. The scenarios cover terminal success and a conflicting payload. No acceptance result has been recorded. First check the Compose build with the current local sbt settings.

### MS01 · Complete · 2026-12-25

Docker Compose created a fresh `retryagain-ms01_data` volume. Flyway applied V001 and V002. The first run failed before HTTP assertions because Cucumber interpreted the explicit zero-argument functions as parameters. Switched all four Scala bindings to direct step bodies. The feature file and receiver are unchanged.

`COMPOSE_PROJECT_NAME=retryagain-ms01 bash scripts/check.sh` passed twice on the same database with an API restart between runs. Each run passed 2 scenarios and 5 steps. Health returned OK, Flyway reported no pending migrations and PostgreSQL contained two SUCCESS/RESOLVED and two FAILED/PENDING records. This covers terminal success and changed-payload conflict. MS02 will exercise the remaining contract cases.

### MS01 · Repository layout verification · 2026-12-25

Integrated the layout from `9f40b0b` and retained the local sbt 2.1.4 setting and Cucumber fix. From `../scala-services`, `sbt receiver/Test/compile` compiled production and test sources on Java 27. From the repository root, `COMPOSE_PROJECT_NAME=retryagain-layout bash scripts/check.sh` passed on a fresh volume and after recreating both containers with that volume. Both runs passed 2 scenarios and 5 steps on Docker Java 21. Flyway reported the schema up to date on restart. The database held two resolved and two pending records. MS02 still needs contract and concurrency coverage.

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

The console will manage callbacks and policies independently. The HTTP-only registration prototype needs revision. See [target design](CALLBACKS_AND_POLICIES.md). No runtime changes or Cucumber work in this planning step.

### MS03 and MS04 · PostgreSQL configuration foundation

Separated [callbacks and policies](CALLBACKS_AND_POLICIES.md) using generated Smithy unions for JSONB and indexed relational keys. Management and receiver compiled. A disposable PostgreSQL 16 check applied V001–V004 with a legacy registration, verified all three endpoint variants and both interval types, shared callback IDs and duplicate rejection. No Cucumber work. Authentication, hosting, delivery, console and policy history remain pending.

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

See [scheduler design and diagrams](scheduler.md). V001 records the retry limit and optional deadline at registration. A bounded operation closes ineligible rows for an assigned scheduler. JUnit passed 41 cases including 13 lifecycle examples. Formatting checks passed. Dispatch and worker execution remain pending.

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

See [configuration, privileges and retention](ACCESS_AND_RETENTION.md). Verified signed sender and operator access, wrong-service rejection, HTTP credential safeguards and opt-in resolved payload redaction. The registry check, formatting checks and 143 sequential Cucumber cases passed, including 33 new cases. The authenticated recovery demo denied anonymous and sender access to management, completed replay and found no synthetic payload or bearer tokens in the four application logs. Tests used local signing keys. External identity provider integration and automatic key rotation remain deployment concerns.


### MS10 · Recovery operations

The [operator API](RECOVERY_OPERATIONS.md) provides scoped UUID and correlation lookup, chronological attempts, pause, resume, revision-checked replay and an audit trail. V001 adds policy pause state, a correlation index and recovery_audit. JUnit passed 166 scenarios, including 23 RecoveryOperations examples. Two concurrent replay requests yielded one 202, one 409 and one audit row. Formatting and module compilation passed. The packaged operator demo recovered a timed-out transaction on its second attempt, verified all three operator actions and rejected replay after SUCCESS.


### MS11 · Management console

The React and TypeScript [console](CONSOLE.md) uses authenticated management routes through a same-origin proxy. The dashboard adds service and group filtering, exact transaction or correlation lookup, state totals and pagination. The console also provides attempt and audit history, replay and pause controls, three callback destination editors, policy configuration and scheduler management.

The sequential JUnit suite passed 175 cases, including nine dashboard API examples. No Cucumber UI suite was added. A disposable Chrome smoke check verified sender denial, operator sign-in, trace and replay, callback and policy creation, scheduler start and sign-out. TypeScript, production bundling, Scala formatting and compilation passed. Browser acceptance remains manual.

### MS11 · Local sender tokens

The local Docker console generates short-lived submit-only tokens for the service in the request. A disposable browser check submitted BillingService with HTTP 202. The issuer rejected anonymous and sender credentials, and returned 404 in external mode. TypeScript and production bundling passed.

### MS12 · Operational readiness

Added authenticated management metrics, threshold checks and a [recovery runbook with measurements](operational-readiness.md). The JUnit runner passed 177 scenarios, including two new metrics examples. Smithy, common and management compiled. Formatting checks passed for common and management. The readiness demo accepted 100 concurrent workload requests with eight workers, raised all three alerts and drained the backlog in four seconds including restart. MS12A records the planned production client lifecycle separately from local issuance.

### MS12A · API client management

Added a Smithy management API, separate retryagain.clients permission, local OAuth client credentials and console controls for registration, rotation with overlap, old-secret retirement, disabling, enabling and administration history. Local registrations persist in the issuer volume. Both APIs accept a configured JWKS endpoint or a pinned public key. Customer-owned identity providers administer clients outside RetryAgain. No external provider was contacted or provisioned.

All 182 JUnit Cucumber scenarios passed. Smithy, common, management, receiver and the TypeScript production build passed. The disposable browser check verified registration, one-time secret display and dismissal, audit history and a generated test token returning HTTP 202. The isolated make clients-demo run verified two groups, cross-service denial, sender denial on management, stale revisions, secret overlap and retirement, disabling and enabling, renewal, JWKS rotation with overlap, actor history and omission of secrets from list results.

### MS12A · Generate a token from a registered application

Local demo administrators can open Submit message from a client row with a short-lived sender token. The issuer uses the registered service and records GENERATE_TOKEN. The console build passed. A disposable browser check verified the client ID, matching policy selection with another service present, HTTP 202 submission, audit visibility and disabled-client denial in both the table and the issuer.

### MS13 · CDK prerequisite stack

Implemented the TypeScript prerequisite project with optional customer VPC, database and broker inputs, private EC2 nodes and dedicated encrypted data volumes, PostgreSQL 16, ECR repositories, role-specific Secrets Manager references, logs and separate Fargate execution and task roles. The runtime contract and teardown instructions are documented.

All 18 local CDK tests passed including all 16 stage and resource combinations. Clean Docker Node builds synthesized development, production and the customer resource example. No resources were deployed. Account-level connectivity, database grants and live IAM validation remain open. MS13.3 installs and validates Kafka on the provisioned hosts. MS14 deploys Fargate services and migrations.

### MS13.1 · CDK configuration

Dedicated installation profiles live under cdk/prerequisite/config and cdk/runtime/config.

### MS13.3 · Kafka on EC2

Added private KRaft bootstrap, persistent volume identity checks, SASL_SSL, worker logins, topic and group ACLs, CloudWatch readiness and an [operations runbook](../cdk/kafka.md). The broker certificate is shared across the cluster and needs manual rotation. Imported broker logins require the ca field.

All 29 CDK tests passed and 12 application profiles synthesized offline. Four messaging JUnit tests passed and messaging, scheduler and executor compiled. `make kafka-test` passed both disposable Docker topologies with a local secrets substitute. The single broker recovered acknowledged records after restart. Three brokers accepted a write with one offline, restored full ISR and returned both records in order after replacement. Both runs rejected invalid credentials, unauthorized writes and mismatched storage identities.

No AWS resources were deployed. Actual EC2 startup, Secrets Manager permissions, private connectivity from tasks, EBS reattachment, CloudWatch alarms and teardown require a live account. These remain MS13.3 acceptance work.

### MS14–19 · Runtime, packaging and operations

See the feature tracker for runtime deployment, archive jobs, release verification, configuration history, directory access and console login.

### MS21 · Enterprise pilot first

Both sample development stacks synthesized offline. The four ECS services have zero desired tasks before migration. All 35 CDK tests passed. Read-only discovery subsequently confirmed the selected profile in us-east-1. No resources were created.

### MS21.1 · Domain-independent OnPrem ingress

The pilot uses CloudFront with an AWS hostname, HTTPS, IPv4 WAF allowlisting and an internal ALB. Direct internal HTTPS remains the enterprise default. The optional regional Cognito client uses ConsoleUrl for both redirects. All 40 CDK tests passed. No AWS deployment was performed.

### MS21.2 · Pilot preparation and AWS bootstrap

RetryAgain-CDKToolkit reached CREATE_COMPLETE in us-east-1 with qualifier raonprem1 and version 34. Its execution role has AdministratorAccess. No external accounts were trusted. Both private profiles passed preflight and synthesis using that qualifier. The prerequisite template contains 118 resources and the runtime contains 54, including the dedicated Cognito pool and clients. All four ECS services start at zero desired tasks. The pilot stacks remain undeployed.

All 41 CDK tests and 357 JUnit Cucumber scenarios passed. Real Cognito login, MFA, machine token claims, WAF and the end-to-end retry workflow require live acceptance.

### MS21.3 · Prerequisite deployment attempt

RDS rejected the dedicated PostgreSQL instance with ServiceLimitExceeded under the AWS free account plan. CloudFormation reached ROLLBACK_COMPLETE for RetryAgain-onprem-prerequisite-dev. All listed resources reached DELETE_COMPLETE, the pilot VPC was absent and RetryAgain-CDKToolkit remained CREATE_COMPLETE. No runtime was deployed. Confirm the account plan and database capacity before retrying.

### MS22 · Standalone local retry loop

A single retryagain schema holds all business tables. One console and a local issuer support the management and receiver APIs. The scheduler and executor use Kafka and record no-op deliveries as attempts without resolving business status. Both CDK apps live directly under cdk. Previous database volumes were retained separately. No automatic data migration is included.

241 JUnit Cucumber scenarios and 35 CDK tests passed. The local Docker demo verified three no-op attempts and EXHAUSTED through both the detail and dashboard APIs. Browser acceptance remains manual.

### MS24 · Kafka transaction ingestion

The Kafka receiver uses dedicated topic-to-service mappings and calls the existing registration service. The console can publish using the sender-authorized bridge. The HTTP direct path is still the default. No database migration was needed.

283 JUnit Cucumber scenarios passed. The real local broker accepted a console failure, a direct SUCCESS and a malformed record. The latter reached the DLQ and the consumer group reported zero lag. A clean disposable stack configured with BillingService and Orders topics passed both Kafka and HTTP demos for Orders. Live broker ACL and TLS provisioning remain deployment responsibilities.

### MS25 · Asynchronous bulk retry operations

Confirmation queues a frozen selection in PostgreSQL. A separate Kafka worker schedules batches with atomic progress and audit records. The console tracks history, individual outcomes and dead letters. Pause, resume, cancellation and reprocessing require an operator reason. Expiry overrides remain separate.

314 sequential JUnit Cucumber scenarios passed. Local Docker verified two-batch scheduling, duplicate confirmation, pause and resume, callback dispatch and audit counts. A fresh isolated stack recovered after worker restart, cancelled outstanding work and replayed an unknown-policy rejection after the policy was created. Browser review is manual.

### MS26 · Callback destinations

[Configuration examples](CALLBACKS_AND_POLICIES.md) cover Kafka broker addresses, SQS queue URLs and SNS topic ARNs. The console supports creating and editing each destination. The local delivery check uses a real Kafka broker and simulated AWS endpoints. External TLS brokers and live AWS delivery remain unverified.

### MS27 · Callback authentication and connectivity

Reconciled the callback, policy history and retry snapshot milestones with their acceptance coverage. MS28 carries the remaining MS02 checks. MS29–MS34 cover policy options, notifications, quarantine, reports, scalability and packaging.

The [credential guide](CALLBACK_AUTH.md) covers shared HTTP and Kafka authentication, AWS profiles and endpoint overrides. Operators can review reference assignments and check saved callbacks without creating retry attempts. Deployment configuration owns secret provisioning and rotation.

All 359 sequential JUnit Cucumber scenarios passed, including 30 new CallbackSecurity scenarios. The console production build passed. The Docker checks verified eight deliveries and eight read-only checks, five authentication modes against a local HTTPS service, and PLAIN plus both SCRAM variants against a TLS Kafka broker. Local console assets, credential listing and the Python callback HEAD response were verified through the proxy. AWS services were simulated. Live IAM role assumption, customer brokers, client certificate handshakes and manual browser review remain external checks.

### MS28 · Transaction reliability and concurrency

The existing receiver and PostgreSQL transaction logic passed all 12 new [receiver reliability scenarios](../scala-services/cucumber-tests/src/test/resources/cucumber/features/ReceiverReliability.feature). The complete sequential JUnit Cucumber suite passed 371 scenarios. Each race starts independent HTTP exchanges against one in-memory app. Separate batches replace the registry and Hikari pool while retaining the database. Tests cover competing registrations, conflict handling, concurrent acknowledgments, service and group isolation, and replay after resolution.

The isolated Docker recovery check restarted the receiver, scheduler and executor. Replaying the two original failures returned RESOLVED and repeating success preserved the initial timestamp, revision and attempt count. Kafka replay produced no additional callbacks. This closes the remaining MS02 verification work.

A success received before the original failure is visible may return 404. Retry that acknowledgment after confirming registration. See the [receiver contract](../README.md#receiver-replay-and-concurrency). No production or schema changes were needed.

### MS29 · Advanced retry policies

Implemented custom delay sequences, manual approval per attempt, and optional business calendars for every strategy. Registration captures the interval and calendar. Both scheduler and executor check delivery windows. Releasing manual work preserves its remaining budget. Successful acknowledgment still resolves it immediately.

All 411 JUnit Cucumber scenarios passed, including 40 new cases. The console production build passed. The isolated [Docker check](../scripts/check-advanced-policies.sh) verified a two-attempt sequence, a single manual release and holiday deferral. Flyway validated the local development database after the V001 update. The refreshed console bundle and MANUAL filter were checked through the local proxy. Browser review remains manual.

### MS30 · Alerting and notifications

[Alert rules](ALERTS.md) evaluate scheduler lag, callback failures, exhaustion and unresolved age globally or by service and group. Management persists incident transitions, retries notifications with stable IDs and routes escalation and recovery through saved callbacks. The console supports rule management, current readings and delivery history.

All 450 sequential JUnit Cucumber scenarios passed, including 39 new Alert.feature cases. The console built successfully. The isolated HTTP check verified a 503 retry, escalation and recovery at both destinations without charging a transaction attempt. The existing eight delivery and eight connectivity checks passed. Flyway validated the updated local baseline. The console assets and both list APIs were verified through the proxy. No rules were enabled in the local installation. Browser review and external delivery checks remain manual.

### MS31 · Quarantine and manual intervention

Added scoped operator actions, atomic revision checks, audit records, console controls and a QUARANTINED filter. [Recovery operations](RECOVERY_OPERATIONS.md) describes release and the per-transaction 24-hour override. Bulk retries continue to respect holds and elapsed deadlines.

Verified 473 scenarios through the JUnit Cucumber runner on fresh PostgreSQL, including concurrent requests, blocked delivery, bounded expiry and late success. Built the console and local management and migrator images. Applied the three constraint changes to the checksum-verified local baseline, validated Flyway and checked the served bundle and authenticated dashboard filter. Browser interaction remains a manual check.

### MS32 · Analytics and recovery reports

Added [recovery reports](RECOVERY_OPERATIONS.md#recovery-reports), daily UTC activity including archived attempts, current outcomes by registration date, mean recovery time, console filters and CSV export.

Verified 481 scenarios through the JUnit Cucumber runner including eight new report cases. Built management and the console, checked CSV formatting and reconciled all additive totals against 30 daily rows through the local authenticated proxy. Interactive console review remains manual.

### MS33 · Performance and scalability

Added make load-test and three sequential Cucumber scenarios with bounded internal concurrency, database checks and latency and throughput reporting. Compared 10,001 rows with scheduler batches of 100 and 50 and bulk batches of 500 and 250. Retained deployment defaults based on the [local results and limitations](PERFORMANCE.md). Both load runs passed and the full JUnit suite passed 484 scenarios on isolated PostgreSQL.

### MS34 · Enterprise installation and release packaging

Built internal candidate 0.1.0-dev.36 with seven native-packager contexts. Included Kafka ingestion in Compose startup, shutdown and the maintenance guard. The verifier checks image membership, manifest coverage, private profile exclusion, inventory and both CDK layers. The extracted installer passed fresh installation, synthetic V002/V003 upgrade, repeat migration, backup, corrupted backup rejection, restore to a new database and authenticated reads after switching to it. The production schema remains V001.

Archive SHA-256 is ee081a4f6e3d3d49d507da486ae716538631af3d6e11a1026fd574926a19ba3a. Verified 660 manifest entries and 133 component records. This candidate supersedes dev.34 and dev.35 and includes the encrypted broker disk fix. The inventory reported no missing license metadata. [Redistribution review](../distribution/REDISTRIBUTION.md) remains outstanding for third-party components. Subsequent packages include the Apache 2.0 license for RetryAgain.

The AWS pilot provisions repositories for four services plus migration. Kafka receiver and bulk retry worker deployment, IAM, topic permissions and transport configuration require separate runtime integration before parity with Compose. Keep the AWS runtime stopped until reviewed.

### MS21.3 · Paid account retry and live prerequisite verification

RetryAgain-onprem-prerequisite-dev in us-east-1 reached UPDATE_COMPLETE. The previous rolled-back stack was empty before deletion. Verified private encrypted PostgreSQL 16.13 available, five immutable ECR repositories, security-group-only inbound rules and one private Kafka 4.2.0 broker. Corrected the wipefs option, verified the new snapshot-free volume identity and used the one-time first-boot procedure in cdk/kafka.md. Confirmed XFS, the same topic ID after the broker update, three in-sync partitions at replication factor one, seven-day retention, scheduler write and executor read ACLs, active quorum leader and both alarms OK.

The stack remains running and incurs charges. No runtime, image publication, SQL role provisioning or migration was performed. Application connectivity and live data-plane checks remain part of MS21. Store live identifiers outside the release package.

### MS21.4 · Live application runtime

The dev prerequisite and runtime stacks reached UPDATE_COMPLETE in us-east-1. Published seven immutable 0.1.0-dev.36 images using the public RDS CA. Updated the source CDK for Kafka ingestion and bulk work. The release archive predates these infrastructure updates. Verified private database logins, Flyway exit 0, application grants and removal of the temporary provisioning job. The live stack runs one task each for management with the console, HTTP receiver, scheduler, executor, Kafka receiver and bulk worker.

All 36 CDK tests passed. Verified three stable Kafka consumer groups, all three healthy ALB target groups, CloudFront console HTML and assets, Cognito redirects, login discovery and unauthenticated API rejection. The initial administrator invitation was requested. First sign-in, TOTP, authenticated submission, retry lifecycle and recovery remain separate acceptance work. Use the stack ConsoleUrl output from an allowed network. Keep the stack running only while needed.

### MS35 · API-first integration and documentation

Published the [integration guide](api/README.md), receiver and management OpenAPI 3.0.2 files and a Postman v2.1 collection. `make openapi` derives them from Smithy. `make api-docs` runs Swagger UI against the local stack. `make openapi-check` checks drift, route coverage, authentication and version headers.

A clean Smithy build reproduced the files. Both OpenAPI documents and the Postman collection passed schema validation. Headless Chrome rendered 58 management operations and three receiver operations. The local proxy returned 401 without credentials and 200 for an authenticated callback listing. Python and curl examples verified failure submission, acknowledgment and a RESOLVED lookup in isolated Compose projects. The hosted GitHub Actions run is pending the next push.
