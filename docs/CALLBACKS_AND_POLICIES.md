# Callback configurations and retry policies

The management console has two workflows. Operators configure a destination under **Callbacks**, then select that callback when creating a **Retry policy** for a transaction service and group. An application continues to send the same transaction envelope.

## Callbacks

A callback describes where to deliver a retry. The proposed Smithy model uses a stable callback ID, a display name and a union that selects exactly one destination. The console displays only the fields for the selected destination.

| Destination | Proposed configuration | Delivery |
| --- | --- | --- |
| HTTP | URL and optional authentication reference | POST the retry message to the URL |
| Kinesis | AWS region, stream name or ARN, partition key strategy and optional role reference | Write a record to the stream |
| Kafka | Cluster reference or bootstrap servers, topic, key strategy and security configuration reference | Publish a record to the topic |

Keep credentials out of policies, execution messages and console responses. Users supply the HTTP or HTTPS endpoint directly, including custom ports and non-secret query parameters. See [credential safeguards and operator access](ACCESS_AND_RETENTION.md). Confirm transport, network and authentication rules for each destination before enabling delivery.

## Retry policies

| Field | Meaning |
| --- | --- |
| transactionServiceName | Originating service |
| transactionGroupName | Transaction group within the service |
| retryCount | Maximum retry attempts. The original failure is excluded. |
| retryExpirySeconds | Optional positive lifetime from registration. Omit for no deadline. See [scheduler](scheduler.md). |
| retryInterval | FIXED with intervalSeconds or BACKOFF with proposed initialDelaySeconds, multiplier and maxDelaySeconds |
| callbackId | Reference to an existing callback selected by the operator |

Keep one active policy per service/group pair. Multiple policies can select the same callback. Reject a missing reference and prevent deletion while a policy still needs the callback. Registered retries retain the endpoint captured at registration.

For example, BillingService / InvoiceGeneration could select an HTTP callback with three retries at a fixed 60-second interval. BillingService / PaymentProcessing could select a Kinesis callback with four retries and successive delays of 30, 60, 120 and 240 seconds. These are examples, not defaults.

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
{"name":"billing-events","endpoint":{"kafka":{"clusterRef":"customer-cluster","topic":"billing-retry"}}}
```

```json
{"transactionServiceName":"BillingService","transactionGroupName":"InvoiceGeneration","callbackId":"550e8400-e29b-41d4-a716-446655440000","retryCount":5,"retryInterval":{"backoff":{"initialDelaySeconds":30,"multiplier":2,"maxDelaySeconds":600}}}
```

The initial HTTP destination supports url and optional authRef. Kinesis supports streamName, region and optional roleRef. Kafka supports clusterRef and topic. The executor resolves references from Typesafe Config at delivery time. Management POST and PUT requests require Content-Type application/json; version=1.0. The local management profile exposes port 8081. Callback types are stored in lowercase.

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

The paths below apply to dedicated installations. Shared workers resolve each reference under `retryagain.executor.destinations.tenants."<tenant-uuid>"` with the same http, kafka and profiles sections. Shared Kinesis delivery requires a roleRef mapped to a tenant profile. Shared workers never fall back to global aliases or ambient AWS credentials.

The executor sends the stored payload as UTF-8 without a wrapper. The stable delivery key derives from tenant UUID, service, group, transaction UUID and attempt number. Recovered executions reuse it. Recipients should handle duplicates.

| Destination | Configuration and delivery |
| --- | --- |
| HTTP | POST with Idempotency-Key and X-Transaction-UUID. Native JSON uses application/json and strings use text/plain. Redirects are disabled. An authRef selects an entry under retryagain.executor.destinations.http with url and authorization fields. The configured HTTPS URL must match exactly. |
| Kafka | clusterRef selects a bootstrap server string under retryagain.executor.destinations.kafka. Set CALLBACK_KAFKA_LOCAL for the local alias. Use a dedicated customer topic. The delivery key is the Kafka record key. This adapter currently uses plaintext brokers. |
| Kinesis | PutRecord uses the configured stream name and region with the delivery key as partition key. The default AWS credentials chain applies unless roleRef maps to an AWS profile name under retryagain.executor.destinations.profiles. A role profile can use STS. |

Use a deployment-specific Typesafe Config file including the application defaults to supply additional aliases. Keep credentials out of callback definitions. Missing references fail the attempt. HTTP 2xx, a Kafka acknowledgment or a successful PutRecord means DELIVERED. Only a SUCCESS submission to the receiver resolves the transaction.

## Version history

Choose **Versions** on a callback or policy in the tenant console. The following management endpoints return newest-first entries with entityId, version, recordedAt and definition.

- GET /management/callbacks/{id}/history
- GET /management/services/{serviceName}/groups/{groupName}/policy/history

The tenant schema records each initial definition and each changed version in configuration_history in the same transaction as the write. Repeating an unchanged PUT, pausing a policy or assigning a scheduler creates no revision. Changing a callback name or endpoint increments callback_version independently of the policy. Deleted definitions remain available through history. A recreated policy starts a new entityId at version 1 under the same service and group.

Registration saves the callback UUID, callback version, endpoint, policy version, retry limit, interval and expiry together. Pending retries use their original settings, including the old destination. Pause the affected policy before retiring an endpoint and account for work already in flight. The history view is read-only. Store credential references only, since definitions survive deletion and transaction payload redaction.
