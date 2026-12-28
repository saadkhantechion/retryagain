#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../scala-services"
export COMPOSE_PROJECT_NAME=recovery-$(uuidgen | tr '[:upper:]' '[:lower:]')
export DEMO_GROUP=demo-original
source ../scripts/demo-auth.sh
stack() {
  docker compose -f compose.yaml -f compose-recovery.yaml --profile scheduler --profile executor --profile management "$@"
}
query() { stack exec -T -e PGOPTIONS=-csearch_path=retryagain db psql -U postgres -At -v ON_ERROR_STOP=1 -c "$1"; }
billing() { stack exec -T billing python /app/client.py "$@"; }
cleanup() {
  result=$?
  if ((result)); then stack logs --tail 12 billing api management scheduler executor || true; fi
  stack down -v || result=1
  exit "$result"
}
trap cleanup EXIT
await_count() {
  for _ in {1..90}; do
    actual=$(query "select count(*) from $1")
    if [[ "$actual" == "$2" ]]; then return; fi
    sleep 1
  done
  echo "Expected $2 rows for $1, found $actual" >&2
  return 1
}
stack up -d --wait --wait-timeout 120 management api billing scheduler
billing register
# The executor is deliberately offline until all four references are durable.
await_count "retry_outbox where published_at is not null" 4
await_count "retry_management where grp='Expiry' and state='EXPIRED'" 1
billing success Before
stack up -d --no-deps executor
await_count "retry_attempts where completed_at is not null" 3
await_count "retry_management where grp in ('Before','During') and state='RESOLVED'" 2
await_count "retry_management r join transactions t using(service,grp,id) where r.grp='Restart' and r.state='EXHAUSTED' and t.status='FAILED'" 1
await_count "retry_attempts a join retry_management r using(retry_management_id) where r.grp='Timeout' and a.outcome='TIMEOUT' and r.state='EXHAUSTED'" 1
await_count "retry_attempts where outcome='DELIVERED' and http_status=200" 2
billing verify
echo "HTTP 200 alone left Restart exhausted. Restarting receiver and workers."
resolved_snapshot="select t.grp,t.occurred_at,r.revision,r.attempts from transactions t
  join retry_management r using(service,grp,id)
  where t.service='Billing' and t.grp in ('Before','During') and t.status='SUCCESS'
  and r.state='RESOLVED' and r.due is null order by t.grp"
before=$(query "$resolved_snapshot")
test "$(query "select count(*) from ($resolved_snapshot) resolved")" = 2
stack restart api scheduler executor
billing replay Before
billing replay During
billing success Before
test "$(query "$resolved_snapshot")" = "$before"
echo "Restart preserved resolved receipts, original success times, revisions and attempt counts."
billing success Restart
await_count "retry_management where state='RESOLVED'" 3

# A new group starts at the earliest offset. Wait for its committed position, not a fixed delay.
export DEMO_GROUP=demo-replay
stack up -d --no-deps --force-recreate executor
for _ in {1..20}; do
  offsets=$(stack exec -T kafka /opt/kafka/bin/kafka-consumer-groups.sh --bootstrap-server kafka:9092 --describe --group "$DEMO_GROUP" 2>/dev/null || true)
  if awk '$2=="retryagain.execution.v1" && $4==4 && $5==4 && $6==0 {ok=1} END {exit !ok}' <<<"$offsets"; then
    echo "$offsets"
    break
  fi
  sleep 1
done
awk '$2=="retryagain.execution.v1" && $4==4 && $5==4 && $6==0 {ok=1} END {exit !ok}' <<<"$offsets"
billing verify
await_count "retry_attempts" 3
await_count "retry_management where state='RESOLVED'" 3
stack exec -T -e PGOPTIONS=-csearch_path=retryagain db psql -U postgres -c "select r.grp,t.status,r.state,a.attempt_number,a.outcome,a.http_status,a.started_at,a.completed_at
  from retry_management r join transactions t using(service,grp,id)
  left join retry_attempts a using(retry_management_id) order by r.grp"
if [[ "${CHECK_OPERATORS:-0}" == 1 ]]; then
  billing operators
  await_count "retry_attempts" 4
fi
if [[ "${CHECK_READINESS:-0}" == 1 ]]; then
  stack stop scheduler
  billing load
  await_count "retry_management where state='PENDING' and due < now()-interval '2 seconds'" 100
  snapshot=$(billing metrics)
  echo "$snapshot"
  status=0
  alerts=$(LAG_SECONDS=2 FAILURES_5M=1 EXHAUSTED_COUNT=1 python3 ../scripts/check-alerts.py <<<"$snapshot") || status=$?
  echo "$alerts"
  [[ $status == 1 && "$alerts" == *oldestDueLagSeconds* && "$alerts" == *callbackFailuresLast5m=1* && "$alerts" == *exhausted=1* ]]
  start=$SECONDS
  stack start scheduler
  await_count "retry_management where grp='Restart' and state='EXHAUSTED'" 100
  echo "Backlog drained in $((SECONDS-start))s including scheduler startup"
  await_count "retry_attempts where outcome='DELIVERED'" 102
  await_count "retry_attempts" 103
  snapshot=$(billing metrics)
  echo "$snapshot"
  python3 -c 'import json,sys
m=json.load(sys.stdin)
assert m["overdue"] == m["oldestDueLagSeconds"] == m["queued"] == 0 and m["exhausted"] == 101' <<<"$snapshot"
fi
stack logs --no-color api scheduler executor management | python3 -c '
import os, sys
needles = ["synthetic invoice", os.environ["DEMO_OPERATOR"], os.environ["DEMO_SENDER"]]
if any(value in line for line in sys.stdin for value in needles):
    raise SystemExit("Sensitive data found in application logs")
print("No synthetic payload or bearer tokens found in application logs")
'
echo "Recovery verified. Replay consumed all four records without another callback."
