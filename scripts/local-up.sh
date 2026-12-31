#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../scala-services"
stack() { docker compose -f ../local-compose.yaml "$@"; }
export LOCAL_AUTH_MODE=external RETRYAGAIN_LOCAL_ISSUER_ADMIN=""
if [[ -z "${RETRYAGAIN_AUTH_JWKS:-}${RETRYAGAIN_AUTH_PUBLIC_KEY:-}${RETRYAGAIN_AUTH_ISSUER:-}${RETRYAGAIN_AUTH_AUDIENCE:-}" ]]; then
  export COMPOSE_PROFILES=demo
  export LOCAL_AUTH_MODE=demo
  export RETRYAGAIN_AUTH_ISSUER=https://demo.invalid RETRYAGAIN_AUTH_AUDIENCE=retryagain-demo
else
  : "${RETRYAGAIN_AUTH_PUBLIC_KEY:-${RETRYAGAIN_AUTH_JWKS:?required}}" "${RETRYAGAIN_AUTH_ISSUER:?required}" "${RETRYAGAIN_AUTH_AUDIENCE:?required}"
fi
stack up -d --force-recreate --wait local-issuer
read_demo() { stack exec -T local-issuer cat "/run/local/$1"; }
if [[ $LOCAL_AUTH_MODE == demo ]]; then
  RETRYAGAIN_AUTH_PUBLIC_KEY=$(read_demo public)
  RETRYAGAIN_LOCAL_ISSUER_ADMIN=$(read_demo admin)
  export RETRYAGAIN_AUTH_JWKS=http://local-issuer:8082/jwks RETRYAGAIN_AUTH_PUBLIC_KEY RETRYAGAIN_LOCAL_ISSUER_ADMIN
fi
if ! stack up -d --wait --wait-timeout 120; then
  if [[ -n "$(stack ps -a --status exited -q migrator)" ]]; then
    logs=$(stack logs --no-color --tail 40 migrator 2>&1 || true)
    if [[ $logs == *"Migration checksum mismatch for migration version 001"* ]]; then
      printf '%s\n' 'The saved PostgreSQL volume uses a different V001. See docs/LOCAL_START.md for how to start with fresh volumes while keeping existing data.' >&2
    fi
    printf '%s\n' "$logs" >&2
  fi
  exit 1
fi
printf 'Console http://%s\n' "$(stack port retry-console 8080)"
printf 'Receiver http://%s/transactions\n' "$(stack port retry-receiver 8080)"
if [[ $LOCAL_AUTH_MODE == demo ]]; then
  read_demo operator | stack exec -T --user 0 retry-callback python /app.py register
  printf 'HTTP callback http://retry-callback:8080/retry (%s)\n' "${LOCAL_SENDER_SERVICE:-BillingService}"
  printf 'Temporary operator token (15 minutes)\n%s\n' "$(read_demo operator)"
  printf 'Sender token for %s (15 minutes)\n%s\n' "${LOCAL_SENDER_SERVICE:-BillingService}" "$(read_demo sender)"
fi
