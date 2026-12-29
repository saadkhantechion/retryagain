# RetryAgain API integration guide

A deployment pipeline can provision a callback, policy and scheduler. An application can then report failures and successes independently. Operators can inspect attempts and initiate recovery from a script, runbook or incident management tool. None of these workflows requires a console session.

| Download | Local base URL | Purpose |
| --- | --- | --- |
| [Management OpenAPI 3.0.2](management.openapi.json) | `http://127.0.0.1:8081` | Configure delivery, control schedulers, administer access, investigate transactions and run recovery jobs |
| [Receiver OpenAPI 3.0.2](receiver.openapi.json) | `http://127.0.0.1:8080` | Check health, submit directly or publish through the Kafka bridge |
| [Postman collection v2.1](retryagain.postman_collection.json) | Both | Import the JSON file into Postman and choose individual operations |

On GitHub, open a file and use **Download raw file**. The specs default to loopback. Override the server URL when generating a client for another deployment. For native Kafka publishing, see [Kafka ingestion](../KAFKA_INGRESS.md).

## Explore the local API

Start the [local stack](../../README.md#quick-start), then run `make api-docs` from the repository root. Open [Swagger UI](http://127.0.0.1:8090). The server uses the default `retryagain-local_default` Docker network and serves assets locally. Ctrl-C stops the documentation container.

1. Choose **Management** and click **Authorize**. Paste the operator token from `make local-token` without the `Bearer` prefix.
2. Expand **List policies** and choose **Try it out** → **Execute**. An empty list is valid.
3. Switch to **Receiver**. Try `GET /health` without credentials. For submissions, authorize with the sender token for the service in the request.

Swagger sends real requests to the local stack. Switching pages clears authorization. Postman users should set private environment values for `operatorToken` and `senderToken`, then fill in the path and query variables required by the selected request. Set `id` for the resource being operated on. Replace sample UUIDs, timestamps, revisions and `replace-me` values. Run requests individually. Running the entire collection would invoke administrative and deletion operations.

## Choose an identity

| Caller | Required access |
| --- | --- |
| Application | `retryagain.submit` and a signed `transactionServiceName` claim matching the submitted service exactly |
| Automation or operations | `retryagain.manage` with appropriate read or write permissions |
| Client or user administrator | Management access plus client or user administration rights. Machine tokens require `retryagain.clients` or `retryagain.users` respectively. |

Configure a dedicated management identity at your trusted issuer for automation. Registering an application in **API Clients** provisions sender access. A sender cannot administer policies. See [authentication](../authentication.md) and [issuer configuration](../ACCESS_AND_RETENTION.md) for deployment details.

For example, after registering `billing-app` for `BillingService` on the local demo issuer, run this in Bash. curl prompts for the one-time client secret. Store it securely for future token requests.

```bash
SENDER_TOKEN=$(curl -fsS --user billing-app \
  --data 'grant_type=client_credentials' http://127.0.0.1:4173/oauth/token |
  python3 -c 'import json,sys; print(json.load(sys.stdin)["access_token"])')
```

Use your issuer's HTTPS token endpoint outside the demo. Keep secrets and tokens out of source control and logs. Request a new token before expiry.

## Run a workflow with Python

The [Python example](example.py) uses only the standard library. It prompts for tokens or reads `OPERATOR_TOKEN` and `SENDER_TOKEN`. By default it lists existing policies. The optional demo creates a unique no-op callback and policy for BillingService, submits a synthetic failure, simulates business success and verifies `RESOLVED` through the management API.

```sh
python3 docs/api/example.py
python3 docs/api/example.py --demo
```

The demo leaves those records for inspection. It simulates recovery before scheduling. Use `make local-http-demo` to exercise actual callback delivery. To adapt the example for a deployment pipeline, look up existing configuration before creating resources, then follow this sequence.

1. Create or update a [callback](../CALLBACKS_AND_POLICIES.md) and use its returned `id` as the policy's `callbackId`.
2. Create the policy for a service and group. Choose a retry budget and interval.
3. Create a scheduler. Use `PUT /management/schedulers/{id}/policies` to assign the intended policy set, then `POST /management/schedulers/{id}/start`.
4. Monitor the transaction and audit history through the [recovery API](../RECOVERY_OPERATIONS.md). Use the latest revision and a meaningful reason for manual replay.

## Submit and acknowledge with curl

Use a configured policy. This example assumes the BillingService and InvoiceDemo pair from the [walkthrough](../USER_GUIDE.md#walk-through-your-first-retry) and a matching sender token in the same shell. Every POST and PUT needs `Content-Type: application/json; version=1.0`, including scheduler actions with no body.

```bash
OPERATOR_TOKEN=$(make -s local-token)
curl -fsS -H "Authorization: Bearer $OPERATOR_TOKEN" \
  http://127.0.0.1:8081/management/policies

TX=$(python3 -c 'import uuid; print(uuid.uuid4())')
STAMP=$(date -u +%Y-%m-%dT%H:%M:%SZ)
curl -i -H "Authorization: Bearer $SENDER_TOKEN" \
  -H 'Content-Type: application/json; version=1.0' \
  http://127.0.0.1:8080/transactions --data @- <<JSON
{
  "contractVersion":"1.0", "transactionUUID":"$TX",
  "transactionTimestamp":"$STAMP", "transactionStatus":"FAILED",
  "transactionServiceName":"BillingService", "transactionGroupName":"InvoiceDemo",
  "transactionPayload":{"invoiceId":"INV-1001"}
}
JSON
```

A new direct failure returns HTTP 202. Preserve the full original envelope for an exact replay. Changing the payload under the same identity can return 409. On `POST /transactions/kafka`, 202 only confirms broker acceptance. Send the following acknowledgment **only after business recovery**, using the same service, group and UUID.

```bash
curl -i -H "Authorization: Bearer $SENDER_TOKEN" \
  -H 'Content-Type: application/json; version=1.0' \
  http://127.0.0.1:8080/transactions --data @- <<JSON
{
  "contractVersion":"1.0", "transactionUUID":"$TX",
  "transactionTimestamp":"$(date -u +%Y-%m-%dT%H:%M:%SZ)",
  "transactionStatus":"SUCCESS", "transactionServiceName":"BillingService",
  "transactionGroupName":"InvoiceDemo"
}
JSON
curl -fsS -H "Authorization: Bearer $OPERATOR_TOKEN" \
  "http://127.0.0.1:8081/management/recovery/BillingService/InvoiceDemo/transactions/$TX"
```

Expect HTTP 200 and `RESOLVED`. The receiver returns plain text by default. Set `Accept: application/json` for a JSON string. Check credentials for 401, permissions and service names for 403, the version header for 415 and the policy or Kafka mapping for 422.

## Maintain the reference

Edit the [Smithy models](../../scala-services/smithydef/src/main/smithy/) and run `make openapi`. Commit both specs and the Postman collection with contract changes. Generated Scala code stays in the build directory.

`make openapi-check` compiles the contracts and checks the published files without rewriting them. The [CI workflow](../../.github/workflows/api-docs.yml) also validates the OpenAPI documents. The exporter accounts for authentication middleware, versioned content types, text responses and HTTP 200 replays. Review those adjustments when changing HTTP middleware.
