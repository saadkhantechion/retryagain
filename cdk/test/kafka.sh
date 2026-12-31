#!/bin/bash
set -euo pipefail
if [[ $# == 0 ]]; then
  bash "$0" single
  exec bash "$0" replicated
fi
stage=$1
echo "Testing $stage Kafka"
nodes="1 2 3"
rf=3
isr=2
voters=1@broker1:9095,2@broker2:9095,3@broker3:9095
if [[ $stage == single ]]; then
  nodes=1
  rf=1
  isr=1
  voters=1@broker1:9095
fi
cd "$(dirname "$0")/.."
image=apache/kafka:4.2.0
run=rakafka-$$
temp=$(mktemp -d)
umask 077
cleanup() {
  for i in $nodes; do
    docker rm -f "$run-$i" >/dev/null 2>&1 || true
    docker volume rm "$run-$i" >/dev/null 2>&1 || true
  done
  docker network rm "$run" >/dev/null || true
  rm -rf "$temp"
}
trap cleanup EXIT
docker network create "$run" >/dev/null
scripts=$PWD/common
get() { [[ -f "$temp/$1" ]] && cat "$temp/$1"; }
put() { [[ ! -f "$temp/$1" ]] && cp "$2" "$temp/$1"; }
describe() { echo '{}'; }
prepare() (
  cd "$temp/$1"
  PROFILE=profile
  source "$PROFILE"
  IDENTITY=identity
  PRODUCER_ARN=scheduler
  CONSUMER_ARN=executor
  SAN=DNS:broker1,DNS:broker2,DNS:broker3
  source "$scripts/identity.sh"
  # Exercise a valid base64url ID that would be parsed as an option after -t.
  if [[ $stage == single ]]; then echo CLUSTER=-kU3OEVBNTcwNTJENDM2Qg >>settings; fi
  source settings
  [[ $(jq -r '.password' ../scheduler) == "$PRODUCER" ]]
  [[ $(jq -r '.password' ../executor) == "$CONSUMER" ]]
  jq -er '.ca|@base64d' ../scheduler | cmp - ca.pem
  chmod 755 .
  chmod 644 ca.pem server.pem settings broker.sh
)
start() {
  docker run -d --cap-drop ALL --security-opt no-new-privileges --name "$run-$1" --network "$run" --network-alias "broker$1" \
    -v "$temp/$1:/run/broker:ro" -v "$run-$1:/var/lib/kafka/data" \
    -e KAFKA_HEAP_OPTS="-Xmx320m -Xms128m" --entrypoint bash "$image" /run/broker/broker.sh
}
for i in $nodes; do
  mkdir "$temp/$i"
  cp common/broker.sh "$temp/$i/"
  cat >"$temp/$i/profile" <<EOF
NODE=$i
HOST=broker$i
VOTERS=$voters
RF=$rf
ISR=$isr
PARTITIONS=1
RETENTION=3600000
EOF
  prepare "$i"
  if [[ $i == 1 ]]; then prepare 1; fi
  start "$i"
done
cmd() { docker exec -w /tmp "$run-1" "$@"; }
broker() { cmd bash /run/broker/broker.sh "$1"; }
retry() {
  for j in {1..12}; do
    if broker "$1"; then return; fi
    sleep 3
  done
  return 1
}
trap 'docker logs "$run-1" 2>&1 | tail -45' ERR
sleep 12
retry setup
retry check
broker test-clients
topic=retryagain.execution.v1
produce() {
  echo "$2" | docker exec -i -w /tmp "$run-1" /opt/kafka/bin/kafka-console-producer.sh --bootstrap-server broker1:9094 --topic "$topic" --sync --command-config "$1.properties" --command-property acks=all
}
produce invalid rejected > "$temp/invalid.log" 2>&1 || true
grep -qi 'SaslAuthenticationException' "$temp/invalid.log" || { cat "$temp/invalid.log"; exit 1; }
produce executor denied > "$temp/executor.log" 2>&1 || true
grep -qi 'AuthorizationException' "$temp/executor.log" || { cat "$temp/executor.log"; exit 1; }
produce scheduler first
if [[ $stage == single ]]; then
  docker rm -f "$run-1"
  prepare 1
  start 1
  sleep 10
  retry check
  broker test-clients
  produce scheduler second
else
  docker rm -f "$run-3"
  produce scheduler second > "$temp/degraded.log" 2>&1 || { cat "$temp/degraded.log"; exit 1; }
  prepare 3
  start 3
  sleep 10
  retry check
fi
cmd /opt/kafka/bin/kafka-console-consumer.sh --bootstrap-server broker1:9094 --topic "$topic" --group retryagain-executor-v1 --from-beginning --max-messages 2 --timeout-ms 30000 --command-config executor.properties > "$temp/messages"
printf 'first\nsecond\n' | diff - "$temp/messages"
for bad in 'CLUSTER=MkU3OEVBNTcwNTJENDM2Qg' 'NODE=2'; do
  cp "$temp/1/settings" "$temp/invalid"
  echo "$bad" >> "$temp/invalid"
  chmod 644 "$temp/invalid"
  if docker run --rm -v "$temp/invalid:/run/broker/settings:ro" -v "$temp/1/broker.sh:/broker.sh:ro" \
    -v "$run-1:/var/lib/kafka/data:ro" --entrypoint bash "$image" /broker.sh; then exit 1; fi
done
echo 'Authenticated quorum, ACLs, replacement, replication and delivery passed'
