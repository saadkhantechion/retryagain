#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../scala-services"
export RETRYAGAIN_TENANT_ID=00000000-0000-0000-0000-000000000001
export COMPOSE_PROJECT_NAME=executorcheck-$(uuidgen | tr '[:upper:]' '[:lower:]')
function stack() { docker compose -f compose.yaml -f compose-executor-check.yaml --profile scheduler --profile executor "$@"; }
function query() { stack exec -T -e PGOPTIONS=-csearch_path=tenant_00000000000000000000000000000001 db psql -U postgres -At -v ON_ERROR_STOP=1 "$@"; }
trap 'stack down -v' EXIT
stack up -d sink executor scheduler
awk '/"""/ {n++; next} n==1' acceptance-tests/src/test/resources/cucumber/features/SchedulerPolling.feature | sed '/INSERT INTO retry_management/,$d' | query
query <<'SQL'
INSERT INTO transactions (service,grp,id,original,payload_is_json,original_context,occurred_at,status)
SELECT service,grp,gen_random_uuid(),original,payload_is_json,original_context,occurred_at,status
FROM transactions CROSS JOIN generate_series(1,2);
INSERT INTO retry_management(service,grp,id,policy_id,policy_version,retry_limit,state,due,interval_snapshot,callback_snapshot)
SELECT t.service,t.grp,t.id,p.policy_id,p.version,1,'PENDING',now(),p.retry_interval,
(case row_number() over (order by t.transaction_id)
when 1 then '{"http":{"url":"http://sink:8000/callback"}}'
when 2 then '{"kafka":{"clusterRef":"local","topic":"billing.invoice"}}'
else '{"kinesis":{"region":"us-east-1","streamName":"billing"}}' end)::jsonb
FROM transactions t join policies p using(service,grp);
SQL
for i in {1..90}; do
  if test "$(query -c 'select count(*) from retry_attempts where completed_at is not null')" = 3; then break; fi
  sleep 1
done
stack logs --tail 10 executor sink
query -c 'select callback_type,outcome,http_status from retry_attempts'
test "$(query -c "select count(*) from retry_attempts where outcome='DELIVERED'")" = 3
test "$(query -c "select count(*) from retry_management where state='EXHAUSTED' and attempts=1")" = 3
message=$(stack exec -T kafka /opt/kafka/bin/kafka-console-consumer.sh --bootstrap-server kafka:9092 --topic billing.invoice --from-beginning --max-messages 1 --timeout-ms 15000)
test "$message" = opaque
echo "All three synthetic deliveries verified"
