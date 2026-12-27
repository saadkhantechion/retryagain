#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
compose() { docker compose -f local-saas-compose.yaml "$@"; }

service=${1:-}
proxy=retry-console
case "$service" in
  retry-platform-service) module=platform; port=8083; binding=PLATFORM_PORT; proxy=platform-console ;;
  platform-console) module=platform-console; port=8080; binding=PLATFORM_CONSOLE_PORT ;;
  retry-mgmt-service) module=management; port=8081; binding=MANAGEMENT_PORT ;;
  retry-receiver) module=receiver; port=8080; binding=RECEIVER_PORT ;;
  tenant-console|retry-console) service=retry-console; module=tenant-console; port=8080; binding=CONSOLE_PORT ;;
  *) echo 'Choose a service using make localsaas-help.' >&2; exit 2 ;;
esac

container=$(compose ps -q "$service")
if [[ -z "$container" ]]; then
  echo "$service is not running. Start the stack with make localsaas-up." >&2
  exit 1
fi
address=$(compose port "$service" "$port")
export "$binding=${address##*:}"

if [[ "$module" == *-console ]]; then
  make "$module-build"
else
  # Demo verification settings exist only in the original startup shell and containers.
  # Reuse them even if this invocation comes from another terminal.
  for setting in RETRYAGAIN_TENANT_DOMAIN RETRYAGAIN_TENANT_ID RETRYAGAIN_AUTH_ISSUER RETRYAGAIN_AUTH_AUDIENCE RETRYAGAIN_AUTH_PUBLIC_KEY RETRYAGAIN_AUTH_JWKS RETRYAGAIN_LOCAL_ISSUER_ADMIN; do
    if [[ "$setting" == RETRYAGAIN_LOCAL_ISSUER_ADMIN && "$module" != management ]]; then continue; fi
    value=$(docker exec "$container" printenv "$setting" || true)
    if [[ "$setting" == RETRYAGAIN_AUTH_ISSUER || "$setting" == RETRYAGAIN_AUTH_AUDIENCE ]]; then test -n "$value"; fi
    export "$setting=$value"
  done
  (cd scala-services && sbt --server "$module/Docker/publishLocal")
fi

compose up -d --no-deps --force-recreate --wait --wait-timeout 120 "$service"
if [[ "$module" != *-console && -n "$(compose ps -q "$proxy")" ]]; then
  # Refresh cached upstream addresses without restarting the console container.
  compose exec -T "$proxy" nginx -s reload
fi
echo "Updated $service at http://$address"
