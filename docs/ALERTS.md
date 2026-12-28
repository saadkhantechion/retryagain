# Alerts and notifications

Use **Alerts → New rule** to choose a signal, threshold and saved callback. Leave service blank for all services or enter an exact service and optionally an exact group. A group requires a service. Viewers can inspect rules and recent notifications. Operators and administrators can create, edit, disable and delete rules.

## Try it locally

1. Create a no-op callback for notifications. A no-op records delivery without sending anything externally.
2. Select **Oldest unresolved failure (seconds)**, set the threshold to 30, and restrict the scope to a test policy. Configure escalation after 60 seconds. A second no-op callback makes the escalation route easy to identify.
3. Submit a failure with a new UUID. The rule opens at the first evaluation at or above 30 seconds. If still breached 60 seconds after opening, it escalates once.
4. Submit SUCCESS for the same service, group and UUID. When no qualifying failures remain, recovery appears in **Recent notifications**. No retry attempt is charged for any alert.

## Signals

| Metric | What the rule measures |
| --- | --- |
| OLDEST_DUE_LAG_SECONDS | Seconds since the earliest eligible pending retry became due. Requires a running scheduler, an unpaused policy, an open calendar and a live deadline. |
| CALLBACK_FAILURES_5M | Count of FAILED, TIMEOUT and ABANDONED attempts completed in the last five minutes, including archived history. |
| EXHAUSTED | Current transactions in EXHAUSTED. Releasing an exhausted retry can clear this signal before business success. |
| UNRESOLVED_SECONDS | Age of the oldest unresolved registration, including manual, expired and exhausted work. Uses server registration time. |

The threshold is inclusive and must be a positive integer. One incident represents the aggregate signal for a rule. An individual transaction resolving does not close the incident while the scoped signal remains above or equal to the threshold.

Management checks up to 50 enabled rules per poll, least recently checked first. The default poll interval is 15 seconds. Set ALERT_POLL_INTERVAL in the management process to change it (minimum one second). The console refreshes every ten seconds outside the editor. An independent [metrics check](operational-readiness.md) remains useful for detecting a management outage.

## Routing and delivery

The initial OPEN goes to the primary callback. Optional escalation requires both a positive delay and a destination. ESCALATED goes to that destination once per continuous incident. RECOVERED goes to the primary and, if escalation occurred, to the distinct secondary. A later breach creates another incident. Changing a rule resets its incident and cancels outstanding deliveries. Deleting a rule preserves history. Requests already in flight may still reach their destination.

Use a dedicated [callback](CALLBACKS_AND_POLICIES.md) that accepts alert JSON. The notification contains event and incident IDs, the rule ID and name, metric, kind, threshold, observation, occurrence time and optional scope. It excludes transaction payloads, transaction identifiers, credentials and endpoint details. The management process uses [callback credentials](CALLBACK_AUTH.md) and needs network and send permissions for the chosen destination.

PostgreSQL persists each transition and its delivery record atomically. The worker leases a delivery for 60 seconds and releases its database connection before sending. Events are ordered per rule and destination. Failed sends get up to three total attempts, eligible 15 and 30 seconds after the preceding claims. An abandoned lease can be reclaimed. A third failure is visible as FAILED. Events are retained until separately cleaned up. The console and API show the latest 100.

A crash after a remote system accepts a message can cause a repeated delivery. Deduplicate by eventId. This also supplies the HTTP Idempotency-Key, Kafka key, Kinesis partition key and FIFO deduplication ID. The default FIFO group is the incident ID.

## API

Use management authentication and the versioned JSON content type. POST /management/alerts creates a rule and returns 201. GET /management/alerts lists rules with the latest readings. GET, PUT and DELETE /management/alerts/{id} read, replace and remove an individual rule. GET /management/alert-events returns recent notifications and delivery status.

Replace the callback IDs with saved destinations in your installation.

~~~json
{
  "name": "Invoices awaiting recovery",
  "enabled": true,
  "metric": "UNRESOLVED_SECONDS",
  "threshold": 300,
  "transactionServiceName": "BillingService",
  "transactionGroupName": "Invoices",
  "callbackId": "d5954046-3fbc-4b1b-8e8b-3599dd505632",
  "escalationAfterSeconds": 600,
  "escalationCallbackId": "bb994046-3fbc-4b1b-8e8b-3599dd505633"
}
~~~

Run bash scripts/check-notifications.sh from the project root after make local-build. The isolated Docker check uses synthetic credentials and a local HTTP sink that returns 503 on its first request. It verifies retry identity, escalation, recovery, payload exclusion and zero transaction attempts.
