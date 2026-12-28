#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
export COMPOSE_PROJECT_NAME=clients-$(uuidgen | tr '[:upper:]' '[:lower:]')
export CONSOLE_PORT=0 MANAGEMENT_PORT=0 RECEIVER_PORT=0
unset RETRYAGAIN_AUTH_PUBLIC_KEY RETRYAGAIN_AUTH_JWKS RETRYAGAIN_AUTH_ISSUER RETRYAGAIN_AUTH_AUDIENCE
stack() { (cd scala-services && docker compose -f ../local-compose.yaml "$@"); }
trap 'stack --profile demo down -v' EXIT
bash scripts/local-up.sh >/dev/null
export CONSOLE_URL="http://$(stack port retry-console 8080)"
export DEMO_OPERATOR=$(stack exec -T local-issuer cat /run/local/operator)
stack exec -T -e PGOPTIONS=-csearch_path=retryagain db psql -U postgres -v ON_ERROR_STOP=1 <<'SQL'
INSERT INTO callbacks(name,endpoint) VALUES ('Test','{"http":{"url":"https://billing.example.com/retry"}}');
INSERT INTO policies(service,grp,version,delay_seconds,callback_id,retry_count,retry_interval)
SELECT 'BillingService',g,1,60,id,3,'{"fixed":{"intervalSeconds":60}}'
FROM callbacks CROSS JOIN (VALUES ('Invoices'),('Refunds')) groups(g);
SQL
python3 scripts/check-clients.py
