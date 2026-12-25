# Callback configurations and retry policies

The management console has two workflows. Operators configure a destination under **Callbacks**, then select that callback when creating a **Retry policy** for a transaction service and group. An application continues to send the same transaction envelope.

## Callbacks

A callback describes where to deliver a retry. The proposed Smithy model uses a stable callback ID, a display name and a union that selects exactly one destination. The console displays only the fields for the selected destination.

| Destination | Proposed configuration | Delivery |
| --- | --- | --- |
| HTTP | URL and optional authentication reference | POST the retry message to the URL |
| Kinesis | AWS region, stream name or ARN, partition key strategy and optional role reference | Write a record to the stream |
| Kafka | Cluster reference or bootstrap servers, topic, key strategy and security configuration reference | Publish a record to the topic |

Keep credentials out of policies, execution messages and console responses. The existing HTTPS allowlist is provisional. Confirm transport, network and authentication rules for each destination before enabling delivery.

## Retry policies

| Field | Meaning |
| --- | --- |
| transactionServiceName | Originating service |
| transactionGroupName | Transaction group within the service |
| retryCount | Maximum retry attempts. Proposed counting excludes the original failure. |
| retryInterval | FIXED with intervalSeconds or BACKOFF with proposed initialDelaySeconds, multiplier and maxDelaySeconds |
| callbackId | Reference to an existing callback selected by the operator |

Keep one active policy per service/group pair. Multiple policies can select the same callback. Reject a missing reference and prevent deletion while a policy still needs the callback. Decide whether callback edits affect already scheduled retries before implementing versioning.

For example, BillingService / InvoiceGeneration could select an HTTP callback with three retries at a fixed 60-second interval. BillingService / PaymentProcessing could select a Kinesis callback with four retries and successive delays of 30, 60, 120 and 240 seconds. These are examples, not defaults.

## Delivery and acknowledgment

The scheduler uses the policy to determine eligibility. Internal Kafka carries execution references. The executor verifies transaction state and revision, resolves the callback, retrieves the payload and invokes the selected adapter. A customer Kafka topic is a separate destination from the internal execution queue.

Record the delivery outcome independently of business success. Only SUCCESS from the originating application resolves the transaction. Before dispatch, discard stale or resolved work. All transports need a stable transaction identity for idempotent handling.

## PostgreSQL storage and current management operations

V001 stores callback identity and name as columns. PostgreSQL derives the indexed callback_type column from the single Smithy union key in endpoint JSONB. The policies table keeps service, grp, version, delay_seconds, retry_count and callback_id as columns. Its retry_interval JSONB holds the fixed or backoff union. A constraint keeps the first delay consistent with the receiver. Foreign keys prevent deletion of callbacks referenced by policies.

| Operation | Path |
| --- | --- |
| Create callback | POST /management/callbacks |
| Retrieve, replace or delete callback | GET, PUT or DELETE /management/callbacks/{id} |
| Create policy | POST /management/policies |
| Retrieve, replace or delete policy | GET, PUT or DELETE /management/services/{serviceName}/groups/{groupName}/policy |

Example request bodies follow. Use the UUID returned by callback creation in the policy.

```json
{"name":"billing-events","endpoint":{"kafka":{"clusterRef":"customer-cluster","topic":"billing-retry"}}}
```

```json
{"transactionServiceName":"BillingService","transactionGroupName":"InvoiceGeneration","callbackId":"550e8400-e29b-41d4-a716-446655440000","retryCount":5,"retryInterval":{"backoff":{"initialDelaySeconds":30,"multiplier":2,"maxDelaySeconds":600}}}
```

The initial HTTP destination supports url and optional authRef. Kinesis supports streamName, region and optional roleRef. Kafka supports clusterRef and topic. Credential resolution and delivery are future work. Management POST and PUT requests require Content-Type application/json; version=1.0. The local management profile exposes port 8081. Callback types are stored in lowercase.

The optional demo policy starts unbound. It is available to the receiver and omitted from management lookup until explicitly bound. Creation may bind an unbound row once, incrementing its version. A second creation returns conflict. PUT takes the same full definition as POST. A policy must match the service and group in its path. Changing a policy increments its version. Replaying the same definition leaves the version unchanged. Historical snapshots remain open.

DELETE returns 204 on success, 404 for a missing resource and 409 when a policy still references the callback or transactions still reference the policy.
