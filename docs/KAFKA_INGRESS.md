# Kafka transaction ingestion

Applications can send the existing [TransactionEnvelope](../scala-services/smithydef/src/main/smithy/transactions.smithy) directly to Kafka. The independent `kafka-receiver` service consumes records with FS2 Kafka and invokes the same FailedTransactionService and PostgreSQL repository as HTTP. Direct producers do not need the HTTP receiver. Ingress is separate from scheduler execution references, Kafka callback destinations and administrative bulk retries.

## Local walkthrough

Run `make local-up` and then `make local-kafka-demo`. The demo sets up a policy, no-op callback and scheduler. It publishes a failure through the console bridge, waits for an attempt, then sends SUCCESS using the Kafka CLI in the broker container. Search Overview for the printed group. The broker has no published host port. Local producers on the Compose network use `kafka:9092`.

For a manual test, create a BillingService / Invoices policy and choose **Submit message → Kafka · Asynchronous**. Generate a test sender token. Submit a FAILED example, check Overview, then use **Prepare SUCCESS for this transaction** and submit the same identity. HTTP remains the default. An authenticated POST to `/transactions/kafka` returns **202 PUBLISHED** after broker acknowledgment. Registration and business validation happen later. A 422 indicates no configured topic for this service or publishing disabled. After a 503, check Overview before retrying the identical message.

## Direct client contract

Send the UTF-8 JSON envelope as the Kafka value (up to 1 MiB). Use a UTF-8 key formed from the exact service, group and canonical lowercase UUID separated by slashes. Use the same key and topic for FAILED and SUCCESS so they follow the same partition order. Publish the failure before its acknowledgment. Do not put access tokens in the record. A matching service and group policy must exist when the failure is consumed.

Example key

```text
BillingService/Invoices/459d4063-fbae-41d5-96cf-9b70aa90f311
```

Example failure

```json
{
  "contractVersion": "1.0",
  "transactionServiceName": "BillingService",
  "transactionGroupName": "Invoices",
  "transactionUUID": "459d4063-fbae-41d5-96cf-9b70aa90f311",
  "transactionTimestamp": "2026-12-25T12:00:00Z",
  "transactionStatus": "FAILED",
  "transactionPayload": {"invoiceId": "INV-1001"}
}
```

For SUCCESS, retain the service, group and UUID, update the timestamp, set transactionStatus to SUCCESS and omit transactionPayload. Retry an uncertain publish with the original message unchanged. The receiver handles identical redeliveries idempotently. A changed failure for the same identity conflicts.

## Topics, configuration and access

The local default topic is `retryagain.transactions.ingress` for `BillingService` or the configured LOCAL_SENDER_SERVICE. For multiple dedicated topics, use a JSON object mapping topic names to services. Configure both publisher and consumer identically. A service has one topic. This example includes the local demo service.

```sh
export KAFKA_INGRESS_TOPICS='{"retryagain.ingress.billing":"BillingService","retryagain.ingress.orders":"Orders"}'
make local-up
```

For a standalone deployment, build `kafkaReceiverService/Docker/publishLocal` in scala-services and use image `retryagain-kafka-receiver:local`. Supply POSTGRES_URL, POSTGRES_USER and POSTGRES_PASSWORD for the migrated application database. Set KAFKA_BOOTSTRAP_SERVERS and either KAFKA_INGRESS_TOPICS or KAFKA_INGRESS_SERVICE with optional KAFKA_INGRESS_TOPIC. Enable the HTTP publisher separately with KAFKA_INGRESS_ENABLED=true on the HTTP receiver. It is enabled in local Compose. The default consumer group is `retryagain-ingress-v1` (KAFKA_INGRESS_GROUP). A new group starts at the earliest retained offset.

Local Compose uses plaintext for development. **Direct producer authorization depends on Kafka broker ACLs.** The receiver checks that the envelope matches the configured topic. It cannot identify the producer from the message. Before opening access, provision distinct producer identities with write permission only for their own ingress topic. Grant the receiver read and group access plus write access to the DLQ. The optional bridge requires produce access to its configured topics and verifies the sender's retryagain.submit grant. Use SASL_SSL with KAFKA_SECURITY_PROTOCOL, KAFKA_USERNAME, KAFKA_PASSWORD and KAFKA_CA_BASE64 (or SYSTEM for the JVM trust store). Keep execution and DLQ topics distinct from ingress. Pre-create topics outside local development and size broker and topic message limits for the payload plus record headers and key.

## Failure handling

Each partition is processed sequentially. Committed offsets advance after successful handling or confirmed dead-letter delivery. Storage outages, DLQ failures and commit errors restart consumption from the committed position. Delivery is at least once. Consumers of the DLQ can deduplicate by the original topic, partition and offset.

Unknown SUCCESS receives two retries at one-second intervals by default. Tune KAFKA_INGRESS_UNKNOWN_RETRIES (0–10) and KAFKA_INGRESS_RETRY_DELAY (0–10 seconds) on the worker. Invalid envelopes, tombstones, invalid keys, unauthorized service/topic pairs, missing policies, conflicts and unresolved acknowledgments go to `retryagain.transactions.ingress.dlq` (KAFKA_INGRESS_DLQ). The key is the source topic, partition and offset separated by colons. Headers include reason, source-topic, source-partition and source-offset. The value retains the original bytes except for tombstones and oversized records, which use an empty value. Restrict access and retention because failed payloads may contain customer data. PostgreSQL retention does not erase broker records.
