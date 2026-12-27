#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../scala-services"
export COMPOSE_PROJECT_NAME=tenant-recovery-$(uuidgen | tr '[:upper:]' '[:lower:]')
export DEMO_GROUP=tenant-original DEMO_SECOND_TENANT=00000000-0000-0000-0000-000000000002
export LOCAL_SENDER_SERVICE=Billing
source ../scripts/demo-auth.sh
export RETRYAGAIN_TENANT_DOMAIN=retryagain.test
stack() {
  docker compose -f compose.yaml -f compose-tenant-recovery.yaml --profile scheduler --profile executor "$@"
}
trap 'stack down -v' EXIT
query() { stack exec -T db psql -U postgres -At -v ON_ERROR_STOP=1 "$@"; }
client() { stack exec -T -e DEMO_SENDER -e DEMO_SECOND_SENDER sink python /app/check.py "$1"; }
await_rows() {
  local sql=$1 expected=$2 actual
  for _ in {1..60}; do
    actual=$(query -c "$sql")
    if [[ "$actual" == "$expected" ]]; then return; fi
    sleep 1
  done
  echo "Expected $expected, found $actual for $sql" >&2
  return 1
}
await_offsets() {
  local offsets
  for _ in {1..24}; do
    offsets=$(stack exec -T kafka /opt/kafka/bin/kafka-consumer-groups.sh --bootstrap-server kafka:9092 --describe --group "$DEMO_GROUP" 2>/dev/null || true)
    if awk '$2=="retryagain.execution.v1" && $4==4 && $5==4 && $6==0 {ok=1} END {exit !ok}' <<<"$offsets"; then
      echo "$DEMO_GROUP committed all four references"
      return
    fi
    sleep 1
  done
  echo "Kafka group did not catch up: $offsets" >&2
  return 1
}
stack up -d --wait db kafka sink
stack run --rm --no-deps migrator
query -c "insert into platform.tenants(tenant_id,tenant_name,subdomain) values ('$DEMO_SECOND_TENANT','Acme','acme')"
stack run --rm --no-deps migrator
query -c "update platform.tenants set status='ACTIVE' where tenant_id='$DEMO_SECOND_TENANT'"
first=tenant_00000000000000000000000000000001
second=tenant_00000000000000000000000000000002
for label in default acme; do
  schema=$first
  if [[ $label == acme ]]; then schema=$second; fi
  query <<SQL
set search_path=$schema;
insert into schedulers(id,name,running) values ('ba204ab2-a5ee-4d24-bac9-a449b2b03251','Billing',true);
insert into callbacks(id,name,endpoint) values ('d5954046-3fbc-4b1b-8e8b-3599dd505632','Billing','{"http":{"url":"http://sink:8000/$label"}}');
insert into policies(policy_uuid,service,grp,version,delay_seconds,callback_id,retry_count,retry_interval,scheduler_id)
values ('55afeca8-2d67-4174-939a-05bafee61cf5','Billing','Invoices',1,1,'d5954046-3fbc-4b1b-8e8b-3599dd505632',1,
        '{"fixed":{"intervalSeconds":1}}','ba204ab2-a5ee-4d24-bac9-a449b2b03251');
SQL
done
stack up -d --no-deps api scheduler
stack exec -T sink python -c '
import time, urllib.request
for _ in range(60):
    try:
        urllib.request.urlopen("http://api:8080/health", timeout=2).close()
        break
    except OSError:
        time.sleep(1)
else:
    raise SystemExit("Receiver unavailable")'
client submit
for schema in "$first" "$second"; do
  await_rows "select count(*) from $schema.retry_outbox where published_at is not null" 2
done
# Resolve just one of two matching references while the executor is offline.
client resolve
stack restart scheduler
stack up -d --no-deps executor
await_offsets
verify() {
  client verify
  for schema in "$first" "$second"; do
    expected=2
    if [[ $schema == "$first" ]]; then expected=1; fi
    test "$(query -c "select count(*) from $schema.retry_attempts")" = "$expected"
    test "$(query -c "select count(*) from $schema.retry_attempts where outcome='DELIVERED'")" = "$expected"
    test "$(query -c "select count(*) from $schema.retry_management where state='EXHAUSTED' and attempts=1")" = "$expected"
    test "$(query -c "select count(*) from $schema.retry_outbox")" = 2
  done
  test "$(query -c "select count(*) from $first.retry_management where state='RESOLVED' and attempts=0")" = 1
}
verify
# A new consumer group must process all old records, even after worker memory is lost.
export DEMO_GROUP=tenant-replay
stack up -d --no-deps --force-recreate executor
await_offsets
verify
echo "Tenant restart and replay isolation verified"
