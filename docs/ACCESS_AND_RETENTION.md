# API access and transaction retention

## Deployment

The receiver and management services verify signed OAuth access tokens locally. Each requires the following Typesafe Config settings. Configure the issuer, audience and either a pinned public key or a JWKS URL. The executor and scheduler do not need an API signing key.

| Environment variable | HOCON setting | Value |
| --- | --- | --- |
| RETRYAGAIN_AUTH_ISSUER | retryagain.auth.issuer | Exact trusted issuer string |
| RETRYAGAIN_AUTH_AUDIENCE | retryagain.auth.audience | Resource identifier expected in aud |
| RETRYAGAIN_AUTH_JWKS | retryagain.auth.jwks | Optional trusted HTTPS JWKS URL. Takes precedence over the pinned key. |
| RETRYAGAIN_AUTH_PUBLIC_KEY | retryagain.auth.public-key | Base64 of a DER SubjectPublicKeyInfo RSA public key, at least 2048 bits |

To convert an issuer-provided PEM **public** key in the shell running Compose, use

```bash
export RETRYAGAIN_AUTH_PUBLIC_KEY="$(openssl pkey -pubin -in issuer-public.pem -outform DER | openssl base64 -A)"
```

The issuer owns the signing key. In pinned mode restart both APIs to rotate the key. In JWKS mode provide a unique kid on every JWT. The Nimbus verifier caches public keys for five minutes, limits refresh frequency, and rejects unresolvable keys. Publish the replacement key before switching signers and keep the previous public key until outstanding tokens expire. Configure the endpoint explicitly. There is no revocation lookup. The only HTTP exception is the internal local demo issuer. See [API clients](authentication.md). Use short-lived tokens. Terminate TLS at a trusted ingress outside the isolated local demo and restrict direct service access. Set trusted clocks on the hosts.

## Authorization


Send one Authorization header with the Bearer scheme. The JWT must use RS256 and typ at+jwt. Supply iss, aud, sub, client_id, jti, iat and exp. The verifier enforces nbf when present and reads a space-separated scope string. Assign service names in the trusted issuer. Do not let callers choose their own service claim. The profile follows [RFC 9068](https://www.rfc-editor.org/rfc/rfc9068.html) and [JWT best practices](https://www.rfc-editor.org/rfc/rfc8725.html).

| Route | Authorization |
| --- | --- |
| GET /health | Public liveness |
| POST /transactions | retryagain.submit and a transactionServiceName claim matching the submitted service exactly, for both FAILED and SUCCESS. Includes every group in that service. |
| Management | retryagain.manage grants operator access including scheduler control. Submission requires a separate sender grant. |

Missing and invalid tokens return 401 with a Bearer challenge. Valid tokens without the required scope or service return 403. Authorization precedes repository access. The APIs do not issue credentials. No external identity provider is needed for tests. The JUnit suite signs synthetic tokens in memory. The isolated recovery demo uses Python 3 and OpenSSL to create an ephemeral local issuer with separate operator and sender tokens.

## Callback and log safeguards

Use [executor destination references](CALLBACKS_AND_POLICIES.md#executor-destinations) for credentials. Reference names accept 1–128 letters, digits, dots, underscores or hyphens. HTTP authentication requires HTTPS and an exact match to the URL configured for the alias. The executor does not follow HTTP redirects. Management rejects URL user information, fragments and common credential query names, including percent-encoded names. Normal query parameters remain supported. Arbitrary strings cannot reliably be classified as secrets. Never embed credentials in URLs, callback names or aliases. Restrict executor network egress to trusted destinations.

The application disables ScalikeJDBC SQL error and timing logs when creating a service pool. Scheduler failure messages report exception classes. Delivery and original JSON values have redacted string representations. The recovery check scans API, management, scheduler and executor logs for synthetic payload and token values. Configure database, ingress and platform logs separately. See [OWASP logging guidance](https://cheatsheetseries.owasp.org/cheatsheets/Logging_Cheat_Sheet.html).

## Resolved payload retention

RESOLVED_RETENTION_DAYS defaults to 0, which disables cleanup. A positive integer enables irreversible redaction. The scheduler sweeps at startup and once per minute in batches bounded by SCHEDULER_BATCH_SIZE. Each day is 24 hours. A row is eligible when its transaction is SUCCESS, its retry is RESOLVED and retry_management.updated_at is at or before the cutoff. Client timestamps do not determine retention.

The sweep clears original payload, callback snapshot, metadata, correlation and failure fields, and other original context except contractVersion. It records redacted_at. Scoped identity, status, timestamps, policy and interval information, outbox references and attempt history remain. Replays for a redacted identity return RESOLVED without restoring data. Payload equality cannot be checked after erasure. Unresolved, exhausted and expired failures remain available for recovery.

This is logical redaction in PostgreSQL. Configure retention of backups, WAL, Kafka records and attempt history separately. V001 changed during prerelease development. Use a fresh database for this schema and preserve any data you need before replacing a development volume.

## Archive jobs

Open **Archives** using an operator token with retryagain.manage. The default standalone worker polls PostgreSQL for queued work and recurring schedules. With EventBridge enabled, management reads and writes the configured Scheduler schedule and invokes Lambda asynchronously for manual requests. Both modes keep run history in PostgreSQL.

### What moves

A transaction qualifies when its status is SUCCESS, its retry state is RESOLVED and the retry's updated_at is at or before the run cutoff. The cutoff is the database time at enqueue minus the requested number of 24-hour days. Pending publications or incomplete attempts exclude the entire transaction. Expired and exhausted failures stay available for operator recovery. The sender timestamp never determines eligibility.

For each eligible transaction, archive_entries records the run and retry identity, including when no delivery attempt was necessary. The batch copies published retry_outbox rows and completed retry_attempts into archived_outbox and archived_attempts in the same PostgreSQL schema. It checks the counts as it removes the live history and commits the rows and run counters together. Primary keys and foreign keys protect the associations. An archive entry prevents a second copy.

Transactions, retry_management, the audit log, payloads and callback snapshots stay in place. The usual recovery detail joins live and archived attempts, so customers do not need to restore an archive to read delivery history. Existing metrics also read both sets. Archiving does not reopen successful transactions, clear sensitive data, move files to object storage or guarantee any reduction in database size. The [payload retention sweep](#resolved-payload-retention) remains independent.

Archive entries, archived history and run records persist until the database is retired. No automatic purge is configured. Include these tables in database backups. If archive tables are lost, restore a consistent database backup into a separate database and verify it before switching applications. Never reinsert archived publications into an active queue to read history.

### Management API

All paths start with `/management/archives`. All POST and PUT requests, including pause and resume with an empty body, use `Content-Type: application/json; version=1.0`. The API accepts ageDays from 1 through 36500 and everyHours from 1 through 8760.

| Method and suffix | Result |
| --- | --- |
| GET | Active run and recent runs, up to 20 total, plus the optional schedule |
| GET /preview?ageDays=30 | Eligible transaction count and preview cutoff, without writes |
| POST /runs with `{"ageDays":30}` | HTTP 202 with job ID and fixed cutoff, or 409 for an unfinished run |
| PUT /schedule with `{"ageDays":30,"everyHours":24}` | Create or update the installation's single recurring schedule |
| POST /schedule/pause | Retain settings and stop future dispatches. Returns the schedule with `paused=true` |
| POST /schedule/resume | Enable the saved schedule. Returns the schedule with `paused=false` |
| DELETE /schedule | HTTP 204. Remove the schedule. Already dispatched work may finish |

Editing a paused schedule keeps it paused. Pause and resume are idempotent and return 404 if the schedule is missing. Manual execution remains available while paused. The standalone worker starts one interval after initial setup and retains the next due time during a pause. It coalesces missed occurrences on resume. The optional `nextRun` is omitted while paused and in EventBridge mode.

### EventBridge configuration

Deploy the [archive Lambda](../scala-services/archive-service/README.md) and configure management with `ARCHIVE_EVENTBRIDGE=true`, `AWS_REGION`, `ARCHIVE_LAMBDA_ARN` and `ARCHIVE_SCHEDULER_ROLE_ARN`. The schedule defaults to `retryagain-archive` in the `default` group. Override these with `ARCHIVE_SCHEDULE_NAME` and `ARCHIVE_SCHEDULE_GROUP`. Use a dedicated schedule and stop the polling worker before switching. Existing database schedules are not migrated automatically.

Management uses the AWS SDK to read, create, update and delete the named schedule, pass its execution role and invoke the archive function. The scheduler role invokes that same function. The API manages hourly rate expressions and supplies the selected age plus the scheduled timestamp in the target input. Scheduler controls the first dispatch and can fire immediately. Manual requests commit a run with the operator and cutoff before invoking the function with its run ID. HTTP 202 acknowledges dispatch. Check the run history for completion. A rejected dispatch marks a still-queued run failed.


### Execution and recovery

Start the `archive` container alongside management. It uses the application database credentials and needs no Kafka connection. The worker processes up to `ARCHIVE_BATCH_SIZE` records per poll (default 100, range 1–1000) and waits `ARCHIVE_POLL_INTERVAL` between polls (default 10 seconds). Closing the browser does not interrupt a run. If the worker is stopped, manual jobs stay queued and due schedules wait until it starts.

For a development deployment from `scala-services/`, build with `sbt --server archiveService/Docker/publishLocal` and run `docker compose --profile archive up -d archive`. The full local stack starts it automatically.

A process interruption rolls back the open transaction. The next worker resumes using the stored cutoff and previously committed entries. A detected batch error rolls back to a savepoint, records FAILED with a sanitized message and preserves earlier counts. Resolve the underlying problem and run the archive again. Already committed entries are skipped. Recurring schedules remain enabled. No worker is started by the in-memory HTTP test registry.

The pre-release schema is in V001. Start with a fresh development database for this revision. Preserve existing data before replacing a volume. The MS15 candidate predates the archive schema.
