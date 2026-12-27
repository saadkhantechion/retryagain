# Recovery operations

Use the [management API](../scala-services/smithydef/src/main/smithy/mgmt-api-recovery.smithy) with an [operator access token](ACCESS_AND_RETENTION.md) carrying `retryagain.manage`. Operators can manage all services. Every request names the service and group. URL-encode each path segment and query value. The base path is `/management/recovery/{serviceName}/{groupName}`.

| Method | Relative path | Result |
| --- | --- | --- |
| GET | `/transactions/{id}` | 200 with transaction summary and chronological attempt history |
| GET | `/transactions?correlationId=trace-42` | 200 with exact matches in the named service and group, newest registrations first |
| GET | `/audit` | 200 with successful changes in reverse audit ID order |
| POST | `/pause` | 204 after holding new dispatches and invalidating queued references |
| POST | `/resume` | 204 after allowing the assigned scheduler to claim due work again |
| POST | `/transactions/{id}/replay` | 202 after granting one further attempt to an eligible failure |

Summary fields include status, state, revision, attempts, retry limit and pause flag. Optional fields include correlation ID, due time and deadline. Attempt entries contain execution UUID, attempt number, callback type, timestamps, outcome and optional HTTP status. Responses omit customer payloads, metadata and endpoint details. Searches and audit results currently return all matching rows without pagination. After retention removes a correlation ID, use the scoped transaction UUID.

## Changing state

Send `Content-Type: application/json; version=1.0` with every POST. Pause and resume accept a JSON body such as `{"reason":"Investigating billing outage"}`. Provide a nonblank reason of up to 500 characters. Avoid customer data and secrets in audit reasons.

Pausing affects only that service and group. It leaves the scheduler running, returns queued retries to PENDING and increments their revisions so old Kafka references are stale. Existing in-flight callbacks can finish. Deadlines continue to advance. Resuming does not start a stopped scheduler or restore expired work.

For replay, read the detail first. Use the revision in that response when submitting a request such as

```json
{
  "reason": "Downstream invoice service restored",
  "expectedRevision": 4
}
```

Only FAILED transactions in EXHAUSTED state with a live deadline or no deadline, intact delivery snapshots, an unpaused group and the current revision qualify. The change increments the retry limit and revision and makes the transaction due immediately. The original attempt count, callback, interval, deadline and history remain intact. A running assigned scheduler is required for delivery. Only an application SUCCESS resolves the transaction.

The authenticated token subject supplies the actor. Each accepted change and its audit row commit in one PostgreSQL transaction. Replay records the transaction UUID and resulting revision. Reads, denied requests and conflicts do not create change records. If a request times out, check detail and audit before trying again.

Invalid reasons return 400. Missing credentials return 401 and insufficient scope returns 403. Missing transactions and missing policies for state changes return 404. A stale revision, an ineligible replay, or repeating the current pause state returns 409. After a conflict, refresh the state before deciding whether to proceed.

## Verify locally

Run `make operator-demo` at the project root with Docker running and the Scala toolchain active. It runs the isolated [recovery demo](../README.md#recovery-demo), looks up the timed-out transaction by correlation ID, verifies denial while paused, resumes, requests one replay and checks the new delivery and SUCCESS acknowledgment. It verifies the audit entries and rejection after success. The disposable project is removed on exit.

The sequential [RecoveryOperations.feature](../scala-services/acceptance-tests/src/test/resources/cucumber/features/RecoveryOperations.feature) suite uses the in-memory management routes with PostgreSQL. Its concurrency scenario submits two requests for the same revision within one When step.
