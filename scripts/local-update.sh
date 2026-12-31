#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
compose() { docker compose -f local-compose.yaml "$@"; }

service=${1:-}
proxy=retry-console
case "$service" in
  retry-mgmt-service) module=management; port=8081; binding=MANAGEMENT_PORT ;;
  retry-receiver) module=receiver; port=8080; binding=RECEIVER_PORT ;;
  retry-console) service=retry-console; module=retry-console; port=8080; binding=CONSOLE_PORT ;;
  archive|scheduler|executor|kafka-receiver|bulk-retry-worker)
    module=$service
    if [[ "$service" == "bulk-retry-worker" ]]; then module=bulkRetryWorker; fi
    if [[ "$service" == "kafka-receiver" ]]; then module=kafkaReceiver; fi
    (cd scala-services && VERSION=local sbt --server "${module}Service/Docker/publishLocal")
    compose up -d --no-deps --force-recreate --wait "$service"
    exit 0 ;;
  *) echo 'Choose a service using make help.' >&2; exit 2 ;;
esac

container=$(compose ps -q "$service")
if [[ -z "$container" ]]; then
  echo "$service is not running. Start the stack with make local-up." >&2
  exit 1
fi
address=$(compose port "$service" "$port")
export "$binding=${address##*:}"

if [[ "$module" == *-console ]]; then
  make "$module-build"
else
  # Demo verification settings exist only in the original startup shell and containers.
  # Reuse them even if this invocation comes from another terminal.
  for setting in RETRYAGAIN_AUTH_ISSUER RETRYAGAIN_AUTH_AUDIENCE RETRYAGAIN_AUTH_PUBLIC_KEY RETRYAGAIN_AUTH_JWKS RETRYAGAIN_LOCAL_ISSUER_ADMIN; do
    if [[ "$setting" == RETRYAGAIN_LOCAL_ISSUER_ADMIN && "$module" != management ]]; then continue; fi
    value=$(docker exec "$container" printenv "$setting" || true)
    if [[ "$setting" == RETRYAGAIN_AUTH_ISSUER || "$setting" == RETRYAGAIN_AUTH_AUDIENCE ]]; then test -n "$value"; fi
    export "$setting=$value"
  done
  (cd scala-services && VERSION=local sbt --server "${module}Service/Docker/publishLocal")
fi

compose up -d --no-deps --force-recreate --wait --wait-timeout 120 "$service"
if [[ "$module" != *-console && -n "$(compose ps -q "$proxy")" ]]; then
  # Refresh cached upstream addresses without restarting the console container.
  compose exec -T "$proxy" nginx -s reload
fi
echo "Updated $service at http://$address"
