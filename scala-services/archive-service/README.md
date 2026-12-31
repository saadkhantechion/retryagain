# Archive worker

The archive worker moves **retry attempts and Kafka publication history** for successfully resolved transactions into archive tables in the same PostgreSQL database. During archiving it deletes rows from only two live tables, `retry_attempts` and `retry_outbox`. The transaction and its final retry state stay in place.

## What moves and what stays

| Live table | Archive table | Data moved for each eligible transaction |
| --- | --- | --- |
| `retry_attempts` | `archived_attempts` | All completed attempts, including execution ID, attempt number, callback type, start and completion times, outcome and HTTP status. Earlier failed or timed-out attempts are included. |
| `retry_outbox` | `archived_outbox` | All published execution references, including execution ID, revision, creation, availability and publication times, and publication token. |

The worker copies every column of each selected row. It deletes the live attempts first, then the live outbox rows. It checks that the number deleted from each table matches the number copied. The copies, deletes, archive entries and progress counters commit together. A failed batch rolls back without undoing earlier committed batches.

- `transactions` keeps the original identity, payload and `SUCCESS` status. A later failure cannot reopen that transaction.
- `retry_management` keeps the `RESOLVED` row and its snapshots. The [scheduler](../scheduler-service/README.md) handles [payload redaction](../../docs/ACCESS_AND_RETENTION.md#resolved-payload-retention) separately.
- `recovery_audit` remains unchanged. Recovery queries can still read archived attempts.

Weekly purge is disabled by default. See the [schedule cutover and rollback guide](../../docs/ACCESS_AND_RETENTION.md#schedule-ownership-and-cutover). Include the archive tables in database backups.

## Which records qualify?

A run covers **all services and transaction groups** in the database. The worker matches each transaction to its retry record by service, group and UUID. It selects every eligible record from the oldest available history through the cutoff, inclusive. There is no lower date bound.

```text
cutoff = database time when the run was queued − (ageDays × 24 hours)
retry_management.updated_at <= cutoff
```

For example, a run queued at noon UTC on 31 January with `ageDays = 30` includes records last updated at or before noon UTC on 1 January. A record updated one second later waits for a later run. The cutoff stays fixed across batches and restarts. The sender's event time and individual attempt timestamps do not determine eligibility.

The worker also requires all of the following.

- `transactions.status = 'SUCCESS'` and `retry_management.state = 'RESOLVED'`. Pending, exhausted and expired retries stay live.
- Every outbox row has a `published_at` timestamp and every attempt has a `completed_at` timestamp. One unfinished item excludes the entire transaction.
- No `archive_entries` row exists for the retry management ID. Even a resolved transaction with no attempts gets an entry so later runs skip it.

## EventBridge Scheduler and Lambda

Run these commands from `scala-services/` to package the Java 21 handler or exercise it locally.

```sh
sbt --server 'archiveService/lambdaZip'
./build.sh --archive-lambda
```

The second command packages the handler automatically. It uses the JUnit [ArchiveSchedule feature](../cucumber-tests/src/test/resources/cucumber/features/ArchiveSchedule.feature), AWS CLI v2, PostgreSQL and Floci. Run on a trusted Docker host. The Lambda override mounts the Docker socket into Floci so it can launch Java runtime containers. The CLI targets a random loopback port with test credentials. No RetryAgain service containers run in this test.

The ZIP is `archive-service/target/archive-lambda.zip`. Configure the target as `retryagain.archive.ArchiveLambda::handle` and let [management](../../docs/ACCESS_AND_RETENTION.md#eventbridge-configuration) configure the target input. The handler also accepts the default Scheduler notification. The handler checks the source and uses the scheduled UTC instant to identify a single global occurrence. A duplicate delivery for a completed occurrence cannot create a second run.

Each invocation opens a managed database pool and closes it on exit. Set the same PostgreSQL connection variables as the worker. Apply Flyway separately before use. Scheduled work uses the age supplied by management, falling back to `ARCHIVE_AGE_DAYS` (default 30 days), and performs up to `ARCHIVE_MAX_BATCHES` (default 100) batches of `ARCHIVE_BATCH_SIZE` transactions. Each batch commits separately. An existing active run takes precedence and keeps its original cutoff. A later invocation continues any unfinished run. Disabling a schedule prevents future dispatches. An in-flight invocation may finish.

This entry point uses Scheduler for timing. It does not poll the database schedule. Compose uses the standalone worker. CDK uses the Java 21 Lambda image published by `make runtime-build`. Keep a single scheduling mechanism per deployment. The console controls the schedule selected by the management configuration. Manual invocation processes only the committed manual run named by its UUID. If the batch budget is exhausted while the schedule is paused, resume scheduling to continue the unfinished run.

## Standalone scheduling and progress

The [management API](../management-service/README.md) stores manual requests and recurring schedules in PostgreSQL. The standalone worker has no HTTP listener. It polls for queued work and due schedules even when management is offline. To check the eligible count before requesting a run, use `GET /management/archives/preview?ageDays=30` on management.

| Setting | Range | Meaning |
| --- | --- | --- |
| `ageDays` | 1–36,500 days | Minimum age at the time the job is queued |
| `everyHours` | 1–8,760 hours | Interval between recurring runs in `archive_schedule` |
| `ARCHIVE_BATCH_SIZE` | 1–1,000, default 100 | Maximum transactions per poll, each with all its history |
| `ARCHIVE_POLL_INTERVAL` | At least 1 millisecond, default 10 seconds | Wait between worker polls |

Only one run can be queued or running at a time. The worker takes the oldest eligible records first. A full batch leaves the run in `RUNNING` until a later poll finds fewer records than the batch limit. The worker then marks it `COMPLETED`.

In `archive_runs`, `archived` counts transactions, `attempts` counts moved attempts and `publications` counts moved outbox rows. Each `archive_entries` row links a retry management ID to the run that archived it.

## Implementation

[ArchiveMain](src/main/scala/retryagain/archive/ArchiveMain.scala) loads [application.conf](src/main/resources/application.conf). [ArchiveBatchRepositoryDefault](src/main/scala/retryagain/archive/ArchiveBatchRepositoryDefault.scala) applies the [settled transaction criteria](../common/src/main/scala/retryagain/common/transaction/ResolvedTransactions.scala) and moves the history. See [archive jobs](../../docs/ACCESS_AND_RETENTION.md#archive-jobs) for setup and recovery instructions.

From `scala-services/`, run `sbt archiveService/compile` to compile this module.


## Global Level 1 purge

The management API provides [policy, preview and confirmation](../../docs/ACCESS_AND_RETENTION.md#level-1-purge). The standalone worker checks the PostgreSQL schedule. In AWS, a separate weekly EventBridge schedule invokes the same Lambda with source `purge.scheduler`. The handler checks the enabled flag and retention period before accepting scheduled work. Manual dispatch uses the existing run UUID. Its operation, cutoff, actor and retention are stored before dispatch.

Both operations share the single active run constraint. Purge batches lock eligible archive entries with their scoped transaction and retry state. They delete the attempts and publications and update the marker and run counters in one transaction. A completed marker prevents repeated deletion and re-archiving. Payload retention is independent. The `archived` transaction counter in a PURGE run represents the number of markers updated.

Run `./build.sh --purge` from `scala-services/` to verify the packaged handler and in-memory management routes against disposable PostgreSQL and Floci.
