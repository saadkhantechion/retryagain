# Callback configurations and retry policies

The management console has two workflows. Operators configure a destination under **Callbacks**, then select that callback when creating a **Retry policy** for a transaction service and group. An application continues to send the same transaction envelope.

## Callbacks

A callback has a stable ID, a display name and exactly one destination. The console displays the fields for the selected destination.

| Destination | Configuration | Delivery |
| --- | --- | --- |
| HTTP | URL and optional authentication reference | POST the retry message to the URL |
| Kinesis | Region, stream name and optional role alias | Write a record to the stream |
| Kafka | Broker addresses or a cluster alias, plus a topic | Publish the payload keyed by the delivery ID |
| SQS | Region, queue URL and optional role alias | Send the payload as the message body |
| SNS | Region, topic ARN and optional role alias | Publish the payload as the message |
| No-op | No settings | Record a delivery without sending data |

Keep credentials out of policies, execution messages and console responses. Users supply the HTTP or HTTPS endpoint directly, including custom ports and non-secret query parameters. See [credential safeguards and operator access](ACCESS_AND_RETENTION.md). Confirm transport, network and authentication rules for each destination before enabling delivery.

## Retry policies

| Field | Meaning |
| --- | --- |
| transactionServiceName | Originating service |
| transactionGroupName | Transaction group within the service |
| retryCount | Maximum retry attempts. The original failure is excluded. |
| retryExpirySeconds | Optional positive lifetime from registration. Omit for no deadline. See [scheduler](scheduler.md). |
| retryInterval | Exactly one of fixed, backoff, sequence or manual |
| businessCalendar | Optional local delivery window and holiday exclusions captured at registration |
| callbackId | Reference to an existing callback selected by the operator |

Keep one active policy per service/group pair. Multiple policies can select the same callback. Reject a missing reference and prevent deletion while a policy still needs the callback. Registered retries retain the endpoint captured at registration.

For example, BillingService / InvoiceGeneration could select an HTTP callback with three retries at a fixed 60-second interval. BillingService / PaymentProcessing could select a Kinesis callback with four retries and successive delays of 30, 60, 120 and 240 seconds. These are examples, not defaults.

### Advanced retry policies

The following policy retries after 60 seconds, then five minutes after the first completion, then one hour after the second completion. Use an existing callback ID in your installation.

~~~json
{
  "transactionServiceName": "BillingService",
  "transactionGroupName": "Invoices",
  "callbackId": "d5954046-3fbc-4b1b-8e8b-3599dd505632",
  "retryCount": 3,
  "retryInterval": {"sequence": {"delaysSeconds": [60, 300, 3600]}},
  "businessCalendar": {
    "timeZone": "America/New_York",
    "weekdays": [1, 2, 3, 4, 5],
    "opensAt": "09:00",
    "closesAt": "17:00",
    "holidays": ["2026-12-25"]
  }
}
~~~

- **Custom sequence** requires one positive integer delay per retry. The console derives the retry count from the comma-separated list. Delays may decrease. After the last attempt, the existing exhausted replay action can authorize one extra attempt.
- **Manual only** uses a retryInterval of {"manual":{}} and a positive retryCount. The receiver returns 202 MANUAL with no due time. Use Replay on a transaction or confirm a bulk operation. Each approval releases one attempt through the assigned running scheduler. A completed attempt without SUCCESS returns to MANUAL until the limit is reached. Acknowledgment remains terminal.
- **Business calendar** works with every interval. Specify UTC or a named IANA zone, distinct ISO weekdays (Monday 1 through Sunday 7), one same-day HH:mm window and optional distinct YYYY-MM-DD local holidays. Opening is inclusive and closing exclusive. Overnight windows are unsupported. Delays use elapsed seconds. If the candidate falls outside the window, delivery waits for the next opening. For example, Friday at closing moves to Monday morning unless Monday is a holiday. The deadline continues to run through closed periods.
- **Edits** affect new transactions. Existing registrations keep their calendar, interval and callback snapshots. Removing the calendar allows unrestricted hours for new work.

## Delivery and acknowledgment

The scheduler uses the policy to determine eligibility. Internal Kafka carries execution references. The executor verifies transaction state and revision, resolves the callback, retrieves the payload and invokes the selected adapter. A customer Kafka topic is a separate destination from the internal execution queue.

Record the delivery outcome independently of business success. Only SUCCESS from the originating application resolves the transaction. Before dispatch, discard stale or resolved work. All transports need a stable transaction identity for idempotent handling.

## PostgreSQL storage and current management operations

V001 stores callback identity and name as columns. PostgreSQL derives the indexed callback_type column from the single Smithy union key in endpoint JSONB. The policies table keeps service, grp, version, delay_seconds, retry_count and callback_id as columns. Its retry_interval JSONB holds the fixed or backoff union. A constraint keeps the first delay consistent with the receiver. Foreign keys prevent deletion of callbacks referenced by policies.

| Operation | Path |
| --- | --- |
| Create callback | POST /management/callbacks |
| List all callbacks | GET /management/callbacks |
| Retrieve, replace or delete callback | GET, PUT or DELETE /management/callbacks/{id} |
| Create policy | POST /management/policies |
| List policies ordered by service and group | GET /management/policies |
| Retrieve, replace or delete policy | GET, PUT or DELETE /management/services/{serviceName}/groups/{groupName}/policy |

Example request bodies follow. Use the UUID returned by callback creation in the policy.

```json
{"name":"billing-events","endpoint":{"kafka":{"bootstrapServers":"broker1.example.com:9093,broker2.example.com:9093","securityProtocol":"SSL","topic":"billing-retry"}}}
```

```json
{"name":"billing-queue","endpoint":{"sqs":{"region":"us-east-1","queueUrl":"https://sqs.us-east-1.amazonaws.com/123456789012/billing"}}}
```

```json
{"name":"billing-topic","endpoint":{"sns":{"region":"us-east-1","topicArn":"arn:aws:sns:us-east-1:123456789012:billing.fifo","messageGroupId":"invoices"}}}
```

```json
{"transactionServiceName":"BillingService","transactionGroupName":"InvoiceGeneration","callbackId":"550e8400-e29b-41d4-a716-446655440000","retryCount":5,"retryInterval":{"backoff":{"initialDelaySeconds":30,"multiplier":2,"maxDelaySeconds":600}}}
```

Management POST and PUT requests require the header `Content-Type: application/json; version=1.0`. Callback types are stored in lowercase.

Every policy requires an existing callback. Creating a second policy for the same service and group returns conflict. PUT takes the same full definition as POST. A policy must match the service and group in its path. Changing a policy increments its version. Replaying the same definition leaves the version unchanged. See [Version history](#version-history) for pending work.

DELETE returns 204 on success, 404 for a missing resource and 409 when a policy still references the callback or transactions still reference the policy.

### List callbacks

`GET /management/callbacks` returns HTTP 200 with a `callbacks` array of the same `id` and `callback` objects returned by the single-record endpoint. Results are ordered by name, then ID. An empty table returns `{"callbacks":[]}`.

## Scheduler management

The [Smithy contract](../scala-services/smithydef/src/main/smithy/mgmt-api-scheduler.smithy) defines the following operations under `/management/schedulers`. POST and PUT use `Content-Type: application/json; version=1.0`.

| Method | Path suffix | Behavior |
| --- | --- | --- |
| POST | collection | Create a scheduler with a unique name, e.g. `{"name":"Billing"}`. Returns 201. |
| GET | collection | List schedulers ordered by name, including their policy references. |
| GET | `/{id}` | Retrieve a scheduler by UUID. |
| PUT | `/{id}` | Rename it without changing its policies. |
| DELETE | `/{id}` | Remove the scheduler and detach its policies. Returns 204. |
| PUT | `/{id}/policies` | Replace all assignments atomically. |

A policy may be unassigned or belong to one scheduler. For example, submit the following body to group two policies.

```json
{
  "policies": [
    {"transactionServiceName":"BillingService","transactionGroupName":"Invoices"},
    {"transactionServiceName":"BillingService","transactionGroupName":"Refunds"}
  ]
}
```

Send `{"policies":[]}` to detach all. Duplicate references return 400, missing resources return 404 and policies owned by another scheduler return 409. Failed requests leave assignments unchanged.

SchedulerControlApi accepts POST `/{id}/start` and POST `/{id}/stop` with the versioned Content-Type header. Both return 202 for an existing scheduler. New schedulers have `running=false`. Stopping prevents new claims and preserves already queued work.


## Executor destinations

Destination references resolve from retryagain.executor.destinations.

The executor sends the stored payload as UTF-8 without a wrapper. The stable delivery key derives from service, group, transaction UUID and attempt number. Recovered executions reuse it. Recipients should handle duplicates.

| Destination | Configuration and delivery |
| --- | --- |
| HTTP | POST with Idempotency-Key and X-Transaction-UUID. Native JSON uses application/json and strings use text/plain. Redirects are disabled. An authRef selects an entry under retryagain.executor.destinations.http with url and authorization fields. The configured HTTPS URL must match exactly. |
| Kafka | Set exactly one of `bootstrapServers` or `clusterRef`. The record key is the delivery ID. |
| SQS | SendMessage requires `sqs:SendMessage` on the queue. Use the regional HTTPS queue URL matching the region. |
| SNS | Publish requires `sns:Publish` on the topic. The ARN must match the region. Subscribers receive the SNS envelope unless raw delivery is enabled. |
| Kinesis | PutRecord uses the configured stream name and region with the delivery key as partition key. The default AWS credentials chain applies unless roleRef maps to an AWS profile name under retryagain.executor.destinations.profiles. A role profile can use STS. |

**Kafka connections.** Enter one or more comma-separated host:port addresses. The executor must reach the bootstrap addresses and the brokers advertised by Kafka. Use `kafka:9092` for the local Docker stack. Choose a dedicated callback topic. Direct connections support PLAINTEXT (default), SSL and SASL_SSL. See [credential references and connection tests](CALLBACK_AUTH.md). The executor keeps internal Kafka credentials separate.

A cluster alias such as `local` looks up a broker list in `retryagain.executor.destinations.kafka`. For example, `{"kafka":{"clusterRef":"local","topic":"billing-retry"}}` uses `CALLBACK_KAFKA_LOCAL` over plaintext. Omit securityProtocol with aliases.

**AWS delivery.** SQS and SNS share the Kinesis credential lookup. Leave roleRef blank for the executor’s default AWS credentials or configure a profile alias. For FIFO destinations ending in `.fifo`, messageGroupId defaults to the transaction UUID. The delivery ID is the deduplication ID. Omit messageGroupId for standard destinations. Keep credentials out of definitions and restrict the executor’s IAM permissions and network access to approved destinations.

A successful HTTP response, Kafka acknowledgment, AWS send or no-op records DELIVERED. Only a SUCCESS submission to the receiver resolves the transaction.

## Version history

Choose **Versions** on a callback or policy in the console. The following management endpoints return newest-first entries with entityId, version, recordedAt and definition.

- GET /management/callbacks/{id}/history
- GET /management/services/{serviceName}/groups/{groupName}/policy/history

The application schema records each initial definition and each changed version in configuration_history in the same transaction as the write. Repeating an unchanged PUT, pausing a policy or assigning a scheduler creates no revision. Changing a callback name or endpoint increments callback_version independently of the policy. Deleted definitions remain available through history. A recreated policy starts a new entityId at version 1 under the same service and group.

Registration saves the callback UUID, callback version, endpoint, policy version, retry limit, interval and expiry together. Pending retries use their original settings, including the old destination. Pause the affected policy before retiring an endpoint and account for work already in flight. The history view is read-only. Store credential references only, since definitions survive deletion and transaction payload redaction.

## No-op callback

POST /management/callbacks accepts {"name":"Discard","endpoint":{"noop":{}}}. The executor completes each attempt without contacting a destination. Original payloads remain subject to retention rules. See the [local walkthrough](CONSOLE.md).

## HTTP delivery headers

The POST body contains the original transaction payload. The executor sends `X-Transaction-UUID`, `X-Transaction-Service` and `X-Transaction-Group`. Decode service and group once as percent-encoded UTF-8. The `Idempotency-Key` identifies the logical attempt. See the [local Python callback](CONSOLE.md#test-a-successful-http-retry) for a SUCCESS acknowledgment example.
