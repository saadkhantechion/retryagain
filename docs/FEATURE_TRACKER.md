# RetryAgain feature tracker

[Milestones and verification history](../PROGRESS.md) · [Local setup](../README.md)

| ID | Capability | Milestones | Current evidence and remaining checks |
| --- | --- | --- | --- |
| RA-001 | Submission and duplicate detection | MS01–02 | MS02 passed exact replay, changed payload, sender extension conflict, unknown group, invalid message and size checks. Verify isolation across service and group boundaries. |
| RA-002 | Atomic success acknowledgment | MS01–02 | First success timestamp preserved on replay. Repeated success, payload-free success and terminal replay passed. Unknown success returns 404. Manual replay after restart returned RESOLVED. Automate restart and race coverage. |
| RA-003 | ScalikeJDBC, PostgreSQL, HikariCP and Flyway OSS | MS01–02, MS15 | Three bigint identity primary keys verified. Standalone migrator verified on fresh PostgreSQL and repeat runs. A failed migration blocked receiver and management startup. Versioned upgrades begin after the first production release. |
| RA-004 | [Callback and policy administration](CALLBACKS_AND_POLICIES.md) | MS03–04 | V001 creates the callback and policy tables directly. PostgreSQL round trips passed for HTTP, Kafka, Kinesis, fixed and backoff. Shared references and conflict handling verified. Callback.feature passed through JUnit using direct http4s route invocation and the PostgreSQL-only Compose stack, including PostgreSQL JSONB assertions. Direct CRUD checks passed for both entities through the shared common module. Policy history pending. |
| RA-005 | Scheduling, leases, SKIP LOCKED claims and outbox | MS05–06 | Pending. Verify competing workers, lease recovery and durable publication. |
| RA-006 | Kafka execution, attempt history and callbacks | MS06–08 | Execution reference passed a JSON round trip without payload. Kafka ports use concrete IO signatures. Outbound HTTP, Kinesis and Kafka adapters, redelivery and acknowledgment races pending. |
| RA-007 | CDK stacks, distribution and upgrades | MS13–15 | Documentation placeholders exist in `cdk-prerequisite/` and `cdk-runtime/`. Implement and verify the stacks separately, then fresh and skipped-release installs. |
| RA-008 | Authentication, authorization and retention | MS09 | Pending. Use synthetic data locally until controls are verified. |
| RA-009 | Operator API and console | MS10–11 | Pending. Provide separate callback and retry policy editors. Verify scoped search, pause, resume, replay, audit trail and dashboard. |
| RA-010 | Observability and resilience | MS12 | Pending. Capture alert, load and failure recovery evidence before considering database partitioning. |
| RA-011 | Smithy4s messages and generated receiver API | MS02, MS06 | Generated service and JSON types compiled. Smithy4s http4s routes, generated client and execution codec tested. Management creation and lookup contracts generated. Delivery contract remains open. |
| RA-012 | Cats Effect registry and native-packager | MS02A | Repository override passed in memory after separating the registry and implementation traits. Both images built from module-local settings and passed all 17 Compose scenarios after a clean build. |

Only Callback.feature is enabled pending guidance for other suites. Record actual results and outstanding checks in the milestone history. Preserve released Flyway migrations.
