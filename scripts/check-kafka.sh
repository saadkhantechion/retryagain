#!/usr/bin/env bash
set -eo pipefail
cd "$(dirname "$0")/../scala-services"
unset RETRYAGAIN_TENANT_DOMAIN
export RETRYAGAIN_TENANT_ID=00000000-0000-0000-0000-000000000001
export COMPOSE_PROJECT_NAME=workercheck-$(uuidgen | tr '[:upper:]' '[:lower:]')
function workercompose() { docker compose -f compose.yaml --profile scheduler "$@"; }
trap 'workercompose down -v >/dev/null 2>&1' EXIT
workercompose up -d scheduler
sleep 4
workercompose stop kafka
function workerquery() { workercompose exec -T -e PGOPTIONS=-csearch_path=tenant_00000000000000000000000000000001 db psql -U postgres -At -v ON_ERROR_STOP=1 "$@"; }
awk '/"""/ {n++; next} n==1' acceptance-tests/src/test/resources/cucumber/features/SchedulerPolling.feature | workerquery
workerquery -c "update retry_management set due=now() where state='PENDING'"
for i in {1..30}; do
  if workercompose logs scheduler | grep 'Publication failed:' >/dev/null; then break; fi
  sleep 1
done
workercompose logs scheduler | grep 'Publication failed:' >/dev/null
workercompose logs --tail 4 scheduler
workerquery -c 'select publication_token is not null,published_at is null from retry_outbox'
test "$(workerquery -c 'select publication_token is not null and published_at is null from retry_outbox')" = t
workercompose start kafka
for i in {1..60}; do
 if test "$(workerquery -c 'select count(*) from retry_outbox where published_at is not null')" = 1; then break; fi
 sleep 1
done
workercompose logs --tail 5 kafka
workercompose logs --tail 4 scheduler
test "$(workerquery -c 'select count(*) from retry_outbox where published_at is not null')" = 1
message=$(workercompose exec -T kafka /opt/kafka/bin/kafka-console-consumer.sh --bootstrap-server kafka:9092 --topic retryagain.execution.v1 --from-beginning --max-messages 1 --timeout-ms 15000)
execution=$(workerquery -c 'select execution_id from retry_outbox')
python3 - "$message" "$execution" <<'PY'
import json, sys
request = json.loads(sys.argv[1])
assert request["tenantId"] == "00000000-0000-0000-0000-000000000001"
assert request["executionUUID"] == sys.argv[2]
assert request["transactionUUID"] == "459d4063-fbae-41d5-96cf-9b70aa90f311"
assert request["recordVersion"] == 1
assert "transactionPayload" not in request
print("Recovered Kafka publication", request["executionUUID"])
PY
