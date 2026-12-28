#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../scala-services"
export COMPOSE_PROJECT_NAME=executorcheck-$(uuidgen | tr '[:upper:]' '[:lower:]')
source ../scripts/demo-auth.sh
export MANAGEMENT_PORT=0
function stack() { docker compose -f compose.yaml -f compose-executor-check.yaml --profile scheduler --profile executor --profile management "$@"; }
function query() { stack exec -T -e PGOPTIONS=-csearch_path=retryagain db psql -U postgres -At -v ON_ERROR_STOP=1 "$@"; }
trap 'stack down -v' EXIT
stack up -d --wait sink executor scheduler management
awk '/"""/ {n++; next} n==1' acceptance-tests/src/test/resources/cucumber/features/SchedulerPolling.feature | sed '/INSERT INTO retry_management/,$d' | query
query <<'SQL'
INSERT INTO transactions (service,grp,id,original,payload_is_json,original_context,occurred_at,status)
SELECT service,grp,gen_random_uuid(),original,payload_is_json,original_context,occurred_at,status
FROM transactions CROSS JOIN generate_series(1,7);
INSERT INTO retry_management(service,grp,id,policy_id,policy_version,retry_limit,state,due,interval_snapshot,callback_snapshot)
SELECT t.service,t.grp,t.id,p.policy_id,p.version,1,'PENDING',now(),p.retry_interval,
(case row_number() over (order by t.transaction_id)
when 1 then '{"http":{"url":"http://sink:8000/callback"}}'
when 2 then '{"kafka":{"clusterRef":"local","topic":"billing.invoice"}}'
when 3 then '{"kafka":{"bootstrapServers":"kafka:9092","topic":"billing.direct"}}'
when 4 then '{"sqs":{"region":"us-east-1","queueUrl":"https://sqs.us-east-1.amazonaws.com/123456789012/billing"}}'
when 5 then '{"sqs":{"region":"us-east-1","queueUrl":"https://sqs.us-east-1.amazonaws.com/123456789012/billing.fifo"}}'
when 6 then '{"sns":{"region":"us-east-1","topicArn":"arn:aws:sns:us-east-1:123456789012:billing"}}'
when 7 then '{"sns":{"region":"us-east-1","topicArn":"arn:aws:sns:us-east-1:123456789012:billing.fifo","messageGroupId":"invoices"}}'
else '{"kinesis":{"region":"us-east-1","streamName":"billing"}}' end)::jsonb
FROM transactions t join policies p using(service,grp);
SQL
for i in {1..90}; do
  if test "$(query -c 'select count(*) from retry_attempts where completed_at is not null')" = 8; then break; fi
  sleep 1
done
stack logs --tail 10 executor sink
query -c 'select callback_type,outcome,http_status from retry_attempts'
test "$(query -c "select count(*) from retry_attempts where outcome='DELIVERED'")" = 8
test "$(query -c "select count(*) from retry_management where state='EXHAUSTED' and attempts=1")" = 8
for topic in billing.invoice billing.direct; do
  message=$(stack exec -T kafka /opt/kafka/bin/kafka-console-consumer.sh --bootstrap-server kafka:9092 --topic "$topic" --from-beginning --max-messages 1 --timeout-ms 15000)
  test "$message" = opaque
done
echo "All eight synthetic deliveries verified"

export PROBE_ADDRESS="$(stack port management 8081)"
export PROBE_TARGETS="$(query -c 'select jsonb_agg(callback_snapshot) from retry_management')"
python3 - <<'CHECK'
import json, os, urllib.request
def post(path, data=None):
    url = "http://" + os.environ["PROBE_ADDRESS"] + "/management/callbacks" + path
    headers = {"Authorization": "Bearer " + os.environ["DEMO_OPERATOR"], "Content-Type":"application/json; version=1.0"}
    req = urllib.request.Request(url, json.dumps(data).encode() if data else None, headers, method="POST")
    with urllib.request.urlopen(req, timeout=25) as response:
        return json.load(response)
targets = json.loads(os.environ["PROBE_TARGETS"])
assert len(targets) == 8
for i, target in enumerate(targets):
    callback = post("", {"name": "Probe"+str(i), "endpoint": target})
    result = post("/" + callback["id"] + "/test")
    print(next(iter(target)), result["detail"])
    assert result["connected"]
CHECK
test "$(query -c 'select count(*) from retry_attempts')" = 8
echo "All eight connection checks verified without new attempts"
