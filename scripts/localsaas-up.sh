#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../scala-services"
stack() { docker compose -f ../local-saas-compose.yaml "$@"; }
export LOCAL_AUTH_MODE=external RETRYAGAIN_LOCAL_ISSUER_ADMIN=""
if [[ -z "${RETRYAGAIN_AUTH_JWKS:-}${RETRYAGAIN_AUTH_PUBLIC_KEY:-}${RETRYAGAIN_AUTH_ISSUER:-}${RETRYAGAIN_AUTH_AUDIENCE:-}" ]]; then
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
stack up -d --wait --wait-timeout 120
printf 'Console http://%s\n' "$(stack port retry-console 8080)"
printf 'Platform dashboard http://%s\n' "$(stack port platform-console 8080)"
printf 'Receiver http://%s/transactions\n' "$(stack port retry-receiver 8080)"
if [[ $LOCAL_AUTH_MODE == demo ]]; then
  printf 'Temporary operator token (15 minutes)\n%s\n' "$(read_demo operator)"
  printf 'Platform administrator token (15 minutes)\n%s\n' "$(read_demo platform)"
  printf 'Sender token for %s (15 minutes)\n%s\n' "${LOCAL_SENDER_SERVICE:-Billing}" "$(read_demo sender)"
fi
