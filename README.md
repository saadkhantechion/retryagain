# retryagain
RetryAgain — Enterprise Transaction Recovery as a Service.  Failures are inevitable. Recovery should be automatic.

## Repository layout

- `cdk-prerequisite/` and `cdk-runtime/` reserve separate AWS CDK projects. Both are currently documentation only.
- `scala-services/` owns the multi-project sbt build and Docker build context. The receiver module contains its Scala source, migrations and Cucumber scenarios.
- Compose and integration checks run from the repository root.

For local compilation on macOS, with SDKMAN initialized and a local `.sdkmanrc` at the repository root, run:

```bash
sdk env
cd scala-services
sbt receiver/compile receiver/Test/compile
```

The sbt launcher reads `scala-services/project/build.properties`. Docker uses its own JDK and launcher independently of SDKMAN.

## Local development on macOS

With Docker Desktop running, run `bash scripts/check.sh` in the project root. This builds the Scala receiver, starts PostgreSQL and the API, and runs Cucumber against the local containers. Use `docker compose logs api` to diagnose startup issues and `docker compose down` to stop containers. PostgreSQL data persists.

Local development only. Use synthetic payloads. The receiver has no authentication and uses a seeded policy. This milestone records retries but does not deliver callbacks. See [feature status](docs/FEATURE_TRACKER.md).

## Try a failure and acknowledgment

```bash
for status in FAILED SUCCESS; do
  curl -i -H 'Content-Type: application/json' http://localhost:8080/v1/transactions -d "{
    \"contractVersion\":\"1.0\",
    \"transactionUUID\":\"459d4063-fbae-41d5-96cf-9b70aa90f311\",
    \"transactionServiceName\":\"BillingService\",
    \"transactionGroupName\":\"InvoiceGeneration\",
    \"transactionTimestamp\":\"2026-12-25T12:00:00Z\",
    \"transactionStatus\":\"$status\",
    \"transactionPayload\":{\"amount\":10}
  }"
done
```

A fresh request returns 202 PENDING. Success returns 200 RESOLVED. Replaying the same failure after success returns 200 RESOLVED. A success message may omit transactionPayload.
