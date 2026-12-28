# MS12 operational readiness

## Check the system

Poll GET /management/metrics with a retryagain.manage bearer token. The route returns one PostgreSQL snapshot across all services. It contains counts and durations only. Use the management API directly on loopback for development and HTTPS for remote access. The local Docker stack runs workers and supports [rule-based notifications](ALERTS.md). Use `make readiness-demo` for an isolated run with Kafka and delivery.

With OPERATOR_TOKEN set in the environment, run the following from the project root.

```bash
set -o pipefail
printf 'Authorization: Bearer %s\n' "$OPERATOR_TOKEN" |
  curl --fail --silent --show-error --max-time 10 --header @- http://127.0.0.1:8081/management/metrics |
  python3 scripts/check-alerts.py
```

The checker exits 0 when healthy, 1 on threshold breach and 2 on invalid input or configuration. Treat failed collection as unknown health. Connect the exit status to your monitoring system and deduplicate repeated alerts. The repository does not send notifications. Start with a one-minute polling interval and measure query cost against production data volumes before increasing frequency.

| Signal | Meaning and default trigger | Response |
| --- | --- | --- |
| overdue, oldestDueLagSeconds | Pending work due on running schedulers, excluding paused groups and expired deadlines. LAG_SECONDS defaults to 60. | Check scheduler health, database connectivity and policy assignment. Restore stopped workers. Confirm lag returns to zero. |
| queued | Work waiting for execution. No default threshold. | If it keeps growing, check unpublished outbox rows, Kafka availability, consumer offsets and executor health. Restart failed workers using the existing consumer group. |
| callbackFailuresLast5m | FAILED, TIMEOUT and ABANDONED attempts completed in the last five minutes. FAILURES_5M defaults to 1. | Inspect attempt history. Verify the destination, network and credentials. Pause the affected group if needed. Watch the rolling window after recovery. |
| exhausted | Current transactions with no attempts remaining. EXHAUSTED_COUNT defaults to 1. | Confirm business status with the application. Follow [audited recovery](RECOVERY_OPERATIONS.md) for an individual replay only when safe. A delivered callback alone does not resolve a failure. |

Avoid resetting offsets or editing retry rows to silence alerts. Verify application success and confirm the audit history. A lag of zero alone does not demonstrate liveness when all schedulers are stopped or groups paused.

## Reproduce the exercise

Run `make readiness-demo` from the repository root. It builds the images, starts a disposable Compose project, exercises a timeout and late success, restarts services and replays four Kafka records. It then stops the scheduler process while leaving its database assignment running, submits 100 distinct requests with eight concurrent clients and waits for all to become overdue. The test uses a two-second lag threshold. After restarting the scheduler it checks completed deliveries, exhausted counts, queue depth and application logs. Cleanup removes only the disposable project and its volumes.

### Observed local run

All 100 requests returned HTTP 202 in 0.436 seconds (229.5 registrations per second). The snapshot showed 100 overdue, two seconds of lag, one timeout and one exhausted transaction. All three alerts fired. Within four seconds including scheduler startup, overdue, lag and queued counts reached zero. The test destination returned HTTP 200 for all 100 deliveries and deliberately sent no success events. Each policy allowed one attempt, so the exhausted count reached 101 including the original timeout. Kafka replay caused no additional callbacks. This short local exercise provides a regression baseline. Production capacity and any need for partitioning require representative workloads.
