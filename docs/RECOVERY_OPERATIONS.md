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
| POST | `/transactions/{id}/quarantine` | 202 after holding a pending, queued, manual or exhausted failure |
| POST | `/transactions/{id}/release` | 202 after removing a hold and checking the remaining budget |
| POST | `/transactions/{id}/override-expiry` | 202 after setting a new deadline 24 hours from now |

Summary fields include status, state, revision, attempts, retry limit and pause flag. Optional fields include correlation ID, due time and deadline. Attempt entries contain execution UUID, attempt number, callback type, timestamps, outcome and optional HTTP status. By default responses omit customer payloads. Operators and administrators can add `?includePayload=true` to the single transaction GET to retrieve the stored `transactionPayload` as text. `payloadIsJson` distinguishes native JSON from string payloads. Both fields are omitted for viewers and after retention. Metadata and endpoint details remain excluded. Searches and audit results currently return all matching rows without pagination. After retention removes a correlation ID, use the scoped transaction UUID.

## Changing state

Send `Content-Type: application/json; version=1.0` with every POST. Pause and resume accept a JSON body such as `{"reason":"Investigating billing outage"}`. Provide a nonblank reason of up to 500 characters. Avoid customer data and secrets in audit reasons.

Pausing affects only that service and group. It leaves the scheduler running, returns queued retries to PENDING and increments their revisions so old Kafka references are stale. Existing in-flight callbacks can finish. Deadlines continue to advance. Resuming does not start a stopped scheduler or restore expired work.

For replay, quarantine, release and override-expiry, read the detail first. Use the revision in that response when submitting a request such as

```json
{
  "reason": "Downstream invoice service restored",
  "expectedRevision": 4
}
```

Only FAILED transactions in MANUAL or EXHAUSTED state with a live deadline or no deadline, intact delivery snapshots, an unpaused group and the current revision qualify. Replay increments the revision and schedules one attempt at the next eligible time. It preserves the limit for MANUAL and increases it by one for EXHAUSTED. The original attempt count, callback, interval, deadline and history remain intact. A running assigned scheduler is required for delivery. Only an application SUCCESS resolves the transaction.

### Holding and releasing work

Quarantine changes a failed transaction to QUARANTINED, clears its due time and increments its revision. Already published Kafka references become stale. Polling, replay and bulk retries skip the hold. You can quarantine during a group pause. An executing callback cannot be quarantined. A late SUCCESS still resolves the transaction.

Release requires an unpaused group and an unexpired deadline, if configured. Release authorizes scheduling under the saved calendar, including for previously manual work. With no remaining attempts the transaction returns to EXHAUSTED and needs explicit replay. Release never grants extra attempts.

Override expiry applies to one elapsed failure at a time, including elapsed work awaiting scheduler cleanup. The group must be active. Holds remain in place. Other failures return to MANUAL or EXHAUSTED according to remaining budget. The operator must separately authorize delivery through release, replay or an eligible new bulk selection. Bulk operations cannot override deadlines. Refresh the revision before each action. The audit records the operator, reason, action, transaction, resulting revision and time.

The authenticated token subject supplies the actor. Each accepted change and its audit row commit in one PostgreSQL transaction. Replay records the transaction UUID and resulting revision. Reads, denied requests and conflicts do not create change records. If a request times out, check detail and audit before trying again.

Invalid reasons return 400. Missing credentials return 401 and insufficient scope returns 403. Missing transactions and missing policies for state changes return 404. A stale revision, an ineligible replay, or repeating the current pause state returns 409. After a conflict, refresh the state before deciding whether to proceed.

## Verify locally

Run `make operator-demo` at the project root with Docker running and the Scala toolchain active. It runs the isolated [recovery demo](../README.md#recovery-demo), looks up the timed-out transaction by correlation ID, verifies denial while paused, resumes, requests one replay and checks the new delivery and SUCCESS acknowledgment. It verifies the audit entries and rejection after success. The disposable project is removed on exit.

The sequential [RecoveryOperations.feature](../scala-services/acceptance-tests/src/test/resources/cucumber/features/RecoveryOperations.feature) suite uses the in-memory management routes with PostgreSQL. Its concurrency scenario submits two requests for the same revision within one When step.

## Bulk retry

Send an authenticated POST to `/management/bulk-retries/preview` with the management content type. The filter follows dashboard query semantics without pagination. Use ISO instants for fromTime (inclusive) and toTime (exclusive). The dateField is occurred by default or attempted for last_attempt_at. Transactions without an attempt time cannot match a bounded attempted range.

```json
{
  "filters": {
    "service": "BillingService",
    "group": "Invoices",
    "state": "EXHAUSTED",
    "failureCode": "TIMEOUT",
    "dateField": "occurred",
    "fromTime": "2026-12-20T00:00:00Z",
    "toTime": "2026-12-26T00:00:00Z",
    "minAttempts": 1
  },
  "allMatching": true
}
```

For selected rows use `allMatching: false` and supply a nonempty `selected` array with service, group, transactionUUID and revision on each entry. Only matching revisions are included. A preview returns matched, eligible, pending, exhausted, expiresAt and previewId. The pending count includes manual releases. Its snapshot excludes payloads. Unconfirmed previews expire after ten minutes and are cleaned up on subsequent previews.

The same operator sends `{"reason":"Downstream service restored","batchSize":500,"delayMillis":250}` to `POST /management/bulk-retries/{previewId}/confirm`. The example shows both optional defaults. HTTP 202 returns operationId (the preview UUID) and status. Submitting the same reason and settings again returns the same operation. Different parameters conflict.

### Processing and controls

The preview writes eligible IDs and revisions to bulk_retry_items. Confirmation atomically records the operation and a bulk_outbox notification. The bulk-retry-worker publishes an operation UUID and generation to retryagain.bulk-retry. It leases each notification for 60 seconds until a committed batch replaces or deletes it. A lost notification can be republished. Old generations and duplicate deliveries cannot grant another retry.

Each batch rechecks the frozen state and revision, skips locked or ineligible records, releases manual attempts, accelerates pending retries within their calendars and grants exhausted transactions one extra attempt. Progress, per-item results, REPLAY audit entries and the next notification commit together. Batch delay controls scheduling per operation. The scheduler and executor still control callback dispatch. The remaining item count on a cancelled operation represents cancelled work.

| Method | Management path | Behaviour |
| --- | --- | --- |
| GET | `/management/bulk-retries` | Confirmed operations newest first |
| GET | `/management/bulk-retries/{operationId}` | Filter snapshot, reason, counts and item outcomes |
| POST | `/management/bulk-retries/{operationId}/control` | Send command PAUSE, RESUME or CANCEL, the current control revision and reason |
| GET | `/management/dead-letters` | Rejection metadata and replay status |
| POST | `/management/dead-letters/{letterId}/redrive` | Send reason to queue one eligible replay |

GET endpoints accept a nonnegative offset and return pages of 25. The control revision changes on operator decisions independently of batch progress. A stale command returns 409. Write permissions are required to confirm, control or reprocess an operation.

### Dead letters

The worker consumes retryagain.bulk-retry.dlq and the configured ingress DLQ. Repeated batch processing failures leave a durable failure notification. After fixing the cause, replaying the failed operation schedules only the unprocessed items. Invalid references are blocked. Database connectivity errors leave the notification outstanding.

Only UNKNOWN_POLICY and UNKNOWN_TRANSACTION ingress rejections with a matching service mapping can be reprocessed. The worker retains their body in dead_letters for up to 24 hours from indexing, with a cleanup sweep every minute. Successful republication clears the stored body and key. The original broker records follow Kafka retention. A REPUBLISHED result confirms publication only. Verify consumption in Overview. Other rejections retain diagnostic metadata only.

Use the same database, Kafka security settings and ingress topic mappings as the Kafka receiver. Override KAFKA_BULK_TOPIC, KAFKA_BULK_DLQ or KAFKA_BULK_GROUP as needed. The worker needs broker read/write access to the bulk topic and bulk DLQ, read access to the ingress DLQ, consumer-group access and produce access to authorized ingress topics for replay. Restrict DLQ writes to trusted services. In local Compose run `make local-update SERVICE=bulk-retry-worker` to rebuild only this worker.

## Recovery reports

Use GET /management/reports/recovery?from=2026-02-01&until=2026-03-01 with management read access. Both dates are required. The interval starts at midnight UTC on the first date and excludes the second date. Choose 1 to 366 days. Optional service and group parameters match names exactly.

The response contains totals and chronological days, including dates with no activity. Each day contains a date and metrics. The report uses one PostgreSQL snapshot.

- Registration counts use retry_management.created_at. Resolved and outstanding reflect the current state of those registrations. Exhausted, expired and quarantined are subsets of outstanding. Earlier dates can change when failures recover.
- Mean recovery seconds measures server registration to the first SUCCESS transition using updated_at on resolved rows. The overall mean weights individual recoveries equally and rounds to whole seconds. The field is absent without recoveries.
- Attempts use started_at from live and archived histories. They can belong to earlier registrations. Delivered counts completed deliveries. Unsuccessful combines failed, timed out and abandoned attempts. In-flight attempts count only toward attempts. Delivery alone does not resolve a transaction.

The response contains aggregate counts and durations only.
