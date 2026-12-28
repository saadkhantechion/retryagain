# Scheduler design

[Milestones](../PROGRESS.md) · [Management API](CALLBACKS_AND_POLICIES.md) · [Lifecycle scenarios](../scala-services/acceptance-tests/src/test/resources/cucumber/features/RetryLifecycle.feature)

The receiver registers work. The scheduler decides when it can run. The executor delivers a callback. Only the originating application can report business success. PostgreSQL owns retry state and Kafka carries references.

**Implemented through MS07** — The worker polls running schedulers and commits claims and outbox entries together. The outbox relay publishes to Kafka. The executor claims current references and records callback outcomes.

## Registration

```mermaid
sequenceDiagram
    participant A as Application
    participant R as Receiver
    participant P as PostgreSQL
    A->>R: POST /transactions FAILED
    R->>P: Begin, match policy by service and group
    alt Missing policy
        P-->>R: No matching scope
        R-->>A: 422 UNKNOWN_POLICY
    else New failure
        R->>P: Insert transaction and opaque payload
        R->>P: Insert PENDING with due time or MANUAL without due time
        R->>P: Commit both rows
        R-->>A: 202 PENDING or MANUAL
    else Existing scoped UUID
        R->>P: Compare original submission and read state
        R-->>A: 200 current state or 409 conflict
    end
```

Within each application schema the transaction key is (service, group, sender UUID). A retry row references that key and the matching policy ID. A scheduler can own several policies. An unassigned policy has no polling worker. Reassignment changes which scheduler may process its work.

| Field | Meaning |
| --- | --- |
| policy_id, policy_version | Identity and version at registration. The composite foreign key prevents cross-scope assignments. |
| retry_limit, attempts | Snapshot of retryCount and number of completed delivery attempts. The initial failure counts as zero. |
| created_at, updated_at | Registration time and last state change. Use UTC instants. |
| due | First delay after registration, then the next eligible instant. Set only for PENDING. |
| expires_at | Registration time plus optional positive retryExpirySeconds. Null means no deadline. |
| lease_owner, lease_until | Paired worker identity and deadline while EXECUTING. Lease expiry permits recovery, distinct from business expiry. |
| last_attempt_at | Time of the latest completed delivery, initially null. |
| revision | Monotonic per-row token. State changes invalidate older messages and worker writes. |

The database clock at registration anchors both initial due time and expiry. Client timestamps, repeated submissions, scheduler downtime and subsequent policy edits do not reset the deadline. Limit and deadline are snapshots. The receiver also stores interval_snapshot and callback_snapshot as JSONB. Policy edits affect new registrations. Scheduler membership stays live.

## Eligibility and claiming

Use the indexed retry rows to find candidates. Join policies for scheduler membership and transactions for status, without fetching the payload. Avoid scanning historical transactions or issuing one lookup per row.

```mermaid
sequenceDiagram
    participant S as Scheduler
    participant DB as PostgreSQL
    participant O as Outbox publisher
    participant K as Internal Kafka
    loop Each poll while running
        S->>DB: Recover expired execution leases for assigned policies
        S->>DB: Close bounded expired or exhausted batch
        DB-->>S: Count changed
        opt Due work across assigned policies
            S->>DB: Begin and lock due PENDING rows, skip locked
            DB-->>S: Scoped IDs and revisions
            S->>DB: Recheck assignment, policy, FAILED state and deadlines
            S->>DB: Set QUEUED, clear due, increment revision
            S->>DB: Insert unique execution references in outbox
            S->>DB: Commit claims and outbox together
        end
    end
    O->>DB: Reserve a current unpublished reference for 30 seconds
    O->>K: Publish stable execution reference
    K-->>O: Acknowledge
    O->>DB: Mark published if reservation token still matches
```

Each poll runs three bounded operations per running scheduler through RetryManagementServiceDefault. RetryManagementRepositoryDefault joins assigned policies in SQL. The claim locks retry rows and takes shared locks on membership and running state. A unique outbox entry records each claimed retry and revision. Recovery increments the revision to invalidate stale owners.

| Priority | Condition | Outcome |
| --- | --- | --- |
| 1 | SUCCESS or RESOLVED | Never dispatch. |
| 2 | Different owner, unassigned or paused | Skip. Elapsed time still counts. |
| 3 | EXECUTING | Leave completion to the owner. Recover abandoned leases separately. |
| 4 | MANUAL, PENDING or QUEUED and now >= expires_at | EXPIRED even before first due. Clear due and increment revision. |
| 5 | PENDING and attempts >= retry_limit | EXHAUSTED. Clear due and increment revision. |
| 6 | PENDING, calendar open, due <= now, under limit, deadline absent or future | Eligible for an atomic claim. |
| 7 | Otherwise | Leave unchanged. |

Never rely on the sweep alone. The claim query independently enforces every eligibility condition since batches are bounded. Retry count changes only after delivery. A broker outage consumes no attempt. Multiple instances can claim separate batches. Use a unique execution ID per logical attempt and tolerate duplicate publication after a crash.

## Execution and timing

[Advanced policy settings](CALLBACKS_AND_POLICIES.md#advanced-retry-policies) are stored on each retry. PostgreSQL retry_open_at adjusts registration, completion and operator releases to the next opening. The scheduler checks the actual poll time too. If Kafka delivery crosses closing time, the executor returns the reference to PENDING with a new revision and due time before starting an attempt. In-flight callbacks may complete outside the window.

```mermaid
sequenceDiagram
    participant K as Kafka
    participant E as Executor
    participant DB as PostgreSQL
    participant A as Client destination
    K->>E: Execution ID, scoped UUID, policy version and revision
    E->>DB: Check status, revision, deadline and QUEUED state
    alt Stale, resolved, duplicate or expired
        E->>DB: Close expired work if still current
        E-->>K: Acknowledge without delivery
    else Valid claim
        E->>DB: Acquire execution lease and read callback and payload
        E->>DB: Commit and release connection
        E->>A: Deliver HTTP, Kinesis or customer Kafka
        A-->>E: Delivery outcome or timeout
        E->>DB: Record outcome once and recheck revision and lease
        alt Success already reported or ownership lost
            E->>DB: Preserve newer state
        else Still owned
            E->>DB: Count attempt, release lease and set next state
        end
        E-->>K: Acknowledge after durable completion
    end
```

The publisher and executor use at-least-once delivery. A crash after external delivery can produce a duplicate. Reuse an idempotency key and fence stale completions with revision and ownership checks. Never hold a database connection while calling a destination or waiting. A callback response, including HTTP 200, only describes delivery.

For attempt number n starting at one, fixed delay is constant. Backoff delay is min(maxDelaySeconds, initialDelaySeconds × multiplier^(n−1)). Cap arithmetic before overflow. Anchor subsequent due times at completion to avoid catch-up bursts.

| Example | Delays in seconds | Due times from 10:00 with negligible execution time |
| --- | --- | --- |
| Fixed 60, limit 3 | 60, 60, 60 | 10:01, 10:02, 10:03 |
| Backoff 30, multiplier 2, cap 120, limit 5 | 30, 60, 120, 120, 120 | 10:00:30, 10:01:30, 10:03:30, 10:05:30, 10:07:30 |

At completion check success first, then expiry, then exhaustion. If another attempt is allowed, calculate its due time. A deadline at 10:03 prevents a 10:03 dispatch even if attempts remain.

## Business acknowledgment

```mermaid
sequenceDiagram
    participant A as Application
    participant R as Receiver
    participant DB as PostgreSQL
    participant E as Executor
    A->>R: POST /transactions SUCCESS
    R->>DB: Begin and mark scoped transaction SUCCESS
    R->>DB: Resolve retry, clear due and lease, bump revision once
    R->>DB: Commit
    R-->>A: 200 RESOLVED
    E->>DB: Check queued message or in-flight completion
    DB-->>E: Resolved or stale revision
    E->>E: Discard stale work
```

Success is terminal even when reported after expiry or exhaustion. A callback already in flight may finish. Its completion must never reopen the transaction.

```mermaid
stateDiagram-v2
    [*] --> MANUAL: manual-only policy
    MANUAL --> PENDING: operator release
    MANUAL --> RESOLVED: SUCCESS
    MANUAL --> EXPIRED: deadline
    EXECUTING --> MANUAL: more approvals available
    QUEUED --> PENDING: window closed before claim
    [*] --> PENDING
    PENDING --> QUEUED: claim and outbox
    QUEUED --> EXECUTING: lease
    EXECUTING --> PENDING: retry allowed or lease recovered
    PENDING --> EXPIRED: deadline
    QUEUED --> EXPIRED: deadline
    EXECUTING --> EXPIRED: deadline at completion or recovery
    PENDING --> EXHAUSTED: limit reached
    EXECUTING --> EXHAUSTED: final attempt
    PENDING --> RESOLVED: SUCCESS
    QUEUED --> RESOLVED: SUCCESS
    EXECUTING --> RESOLVED: SUCCESS
    EXHAUSTED --> RESOLVED: late SUCCESS
    EXPIRED --> RESOLVED: late SUCCESS
    RESOLVED --> [*]
```

## Testing approach

Run sequentially with the JUnit runner. Seed the exact policy, transaction and retry state, invoke the scheduler directly at a supplied instant, and assert the database and affected-row count. Exercise equality boundaries, repeated checks, unrelated schedulers, late success and small batches without sleeping. SchedulerPolling.feature runs competing claims inside one scenario and verifies lease recovery. Outbox.feature covers publication, recovery and stale acknowledgments. Executor.feature covers duplicate claims, scope, callback races, expiry and lease recovery.


## Kafka publication

SchedulerMain runs the poller and relay concurrently. OutboxRepositoryDefault reserves one due reference using SKIP LOCKED and commits before the network call. Only the current QUEUED revision of an unexpired FAILED transaction qualifies. Stopping a scheduler prevents new claims. Previously committed claims remain eligible for publication.

KafkaExecutionPublisherDefault uses `service/group/transactionUUID` as the partition key. The executor checks the key against the reference before selecting the application schema. It sends the Smithy ExecutionRequest with producer idempotence and acks=all. No payload or callback credentials leave PostgreSQL. The relay records published_at only after acknowledgment and only with the current reservation token. A failed or interrupted send becomes eligible 30 seconds after reservation. Publication never increments attempts.

A crash between Kafka acknowledgment and the database update can produce two messages with the same execution UUID and revision. The executor rechecks state and revision atomically before dispatch, including when SUCCESS races with publication.


## Execution history and offsets

The consumer polls one record at a time with automatic commits disabled. For a well-formed reference it commits the offset after handling returns. Database errors restart the consumer without committing. A malformed reference is logged by partition and offset and skipped.

The claim checks outbox identity, scope, policy UUID and registered version, revision, status, budget and deadline under a retry row lock. It sets a 60-second execution lease and inserts a STARTED retry_attempts row in the same transaction. The executor releases the connection before delivery. Completion records the outcome, HTTP status when applicable and completion time. If SUCCESS arrives during execution, the receiver counts the active attempt and clears the lease atomically. Executor completion then only updates history. If completion wins the race, SUCCESS preserves the recorded count. A queued reference that never started adds no attempt. Scheduler recovery marks interrupted STARTED history ABANDONED and can schedule a replacement execution without incrementing the completed attempt count.

Delivery is at least once. An interrupted process can lose confirmation of an external side effect. The receiving service must handle duplicates using the stable delivery key.


## Group operations

An operator can [pause a group or grant an extra attempt](RECOVERY_OPERATIONS.md) without changing other groups on its scheduler. Group pause invalidates queued references and blocks new claims. Stopping a scheduler alone preserves existing claims. Replay follows the normal PENDING to QUEUED path through the transactional outbox.
