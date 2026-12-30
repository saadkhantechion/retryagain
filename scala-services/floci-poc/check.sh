#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
sbt --server 'flociPoc/lambdaZip'
project="ra-probe-$(uuidgen | tr '[:upper:]' '[:lower:]')"
export POSTGRES_PORT=0 FLOCI_PORT=0
compose=(docker compose -p "$project" -f compose-ftests.yaml -f floci-poc/compose.yaml)
cleanup() {
  if [[ $1 != 0 ]]; then "${compose[@]}" logs --tail 35 floci; fi
  "${compose[@]}" down --volumes
}
trap 'cleanup $?' EXIT
"${compose[@]}" up -d --wait
endpoint="http://$("${compose[@]}" port floci 4566)"
export AWS_ACCESS_KEY_ID=test AWS_SECRET_ACCESS_KEY=test AWS_EC2_METADATA_DISABLED=true AWS_PAGER=""
localaws() { aws --endpoint-url "$endpoint" --region us-east-1 "$@"; }
query() { "${compose[@]}" exec -T db psql -U postgres -d retryagain_ftests -At -v ON_ERROR_STOP=1 -c "$1"; }
query "create table invocations (source text not null check(source='scheduler'), received timestamptz default clock_timestamp())"
curl -sS --retry 15 --retry-connrefused --retry-delay 1 "$endpoint/" >/dev/null
role=arn:aws:iam::000000000000:role/probe
arn=$(localaws lambda create-function --function-name probe --runtime java21 \
  --architectures arm64 --role "$role" --handler retryagain.poc.Probe::handle \
  --memory-size 512 --timeout 30 --zip-file fileb://floci-poc/target/probe.zip \
  --query FunctionArn --output text)
localaws lambda wait function-active-v2 --function-name probe
target=$(printf '{"Arn":"%s","RoleArn":"%s","Input":"{\\"source\\":\\"scheduler\\"}"}' "$arn" "$role")
schedule() {
  localaws scheduler "$1" --name probe --schedule-expression 'rate(1 minute)' \
    --flexible-time-window Mode=OFF --target "$target" --state "$2"
  [[ $(localaws scheduler get-schedule --name probe --query State --output text) == "$2" ]]
  echo "$(date -u) $2"
}
count() { query 'select count(*) from invocations'; }
await_write() {
  local deadline=$((SECONDS + 105))
  until [[ $(count) -gt $1 ]]; do
    if ((SECONDS >= deadline)); then echo "No scheduled write" >&2; return 1; fi
    sleep 2
  done
  query 'select * from invocations order by received'
}
schedule create-schedule ENABLED
await_write 0
schedule update-schedule DISABLED
before=$(count)
sleep 75
[[ $(count) == "$before" ]]
echo "No new writes during 75 seconds disabled"
schedule update-schedule ENABLED
await_write "$before"
localaws scheduler delete-schedule --name probe
localaws lambda delete-function --function-name probe
echo "Scheduled writes, pause and resume passed"
