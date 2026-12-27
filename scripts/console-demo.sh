#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../scala-services"
export LOCAL_SENDER_SERVICE=Billing RECEIVER_PORT=0
source ../scripts/demo-auth.sh
export RETRYAGAIN_TENANT_ID=00000000-0000-0000-0000-000000000001
export COMPOSE_PROJECT_NAME=console-$(uuidgen | tr '[:upper:]' '[:lower:]')
export MANAGEMENT_PORT=0
export CONSOLE_PORT=${CONSOLE_PORT:-4173}
stack() { docker compose -f compose.yaml --profile console "$@"; }
trap 'stack down -v' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
stack up -d --wait --wait-timeout 120 console
stack exec -T -e PGOPTIONS=-csearch_path=tenant_00000000000000000000000000000001 db psql -U postgres -v ON_ERROR_STOP=1 <<'SQL'
INSERT INTO schedulers(name,running) VALUES ('Billing retries',true),('Fulfillment',false);
INSERT INTO callbacks(name,endpoint) VALUES
('Invoice webhook','{"http":{"url":"https://billing.example.com/retry"}}'),
('Order stream','{"kinesis":{"streamName":"orders","region":"us-east-1"}}'),
('Return events','{"kafka":{"clusterRef":"warehouse","topic":"returns"}}');
INSERT INTO policies(service,grp,version,delay_seconds,callback_id,retry_count,retry_interval,scheduler_id)
SELECT svc,g,1,60,c.id,3,'{"fixed":{"intervalSeconds":60}}',s.id FROM
(VALUES ('Billing','Invoices','Invoice webhook','Billing retries'),('Orders','Shipments','Order stream','Fulfillment'),
 ('Orders','Returns','Return events','Fulfillment')) d(svc,g,destination,worker)
JOIN callbacks c ON c.name=d.destination JOIN schedulers s ON s.name=d.worker;
INSERT INTO transactions(service,grp,id,original,payload_is_json,original_context,occurred_at,status)
SELECT p.service,p.grp,gen_random_uuid(),'synthetic',false,
 jsonb_build_object('contractVersion','1.0','transactionCorrelationId',upper(left(p.grp,3))||'-'||(8042-n)),
 now()-n*interval '2 minutes',case when n%6=5 then 'SUCCESS' else 'FAILED' end
FROM generate_series(0,35) n JOIN policies p ON p.policy_id=1+n%3 ORDER BY n;
INSERT INTO retry_management(service,grp,id,policy_id,policy_version,retry_limit,attempts,state,due,expires_at,updated_at,interval_snapshot,callback_snapshot)
SELECT t.service,t.grp,t.id,p.policy_id,1,3,case when st='EXHAUSTED' then 3 else 1 end,st,
 case when st='PENDING' then now()+interval '1 minute' end,
 case when st='EXPIRED' then t.occurred_at end,t.occurred_at,p.retry_interval,c.endpoint
FROM transactions t JOIN policies p USING(service,grp) JOIN callbacks c ON c.id=p.callback_id
CROSS JOIN LATERAL (SELECT (ARRAY['EXHAUSTED','PENDING','QUEUED','PENDING','EXPIRED','RESOLVED'])[1+(t.transaction_id-1)%6] st) states;
INSERT INTO retry_outbox(retry_management_id,revision,created_at,published_at)
SELECT retry_management_id,n,updated_at,updated_at FROM retry_management r CROSS JOIN LATERAL generate_series(1,r.attempts) n;
UPDATE retry_management SET revision=attempts+1;
INSERT INTO retry_attempts(execution_id,retry_management_id,attempt_number,callback_type,started_at,completed_at,outcome,http_status)
SELECT o.execution_id,r.retry_management_id,o.revision,jsonb_object_keys(r.callback_snapshot),
 updated_at-(attempts-o.revision)*interval '1 minute'-interval '1 second',updated_at-(attempts-o.revision)*interval '1 minute',
 case when state='RESOLVED' then 'DELIVERED' else 'FAILED' end,case when callback_snapshot ? 'http' then 503 end
FROM retry_outbox o JOIN retry_management r USING(retry_management_id);
SQL
export CONSOLE_URL="http://$(stack port console 8080)"
if (( $# )); then "$@"; exit; fi
printf '\nOpen %s\nTemporary operator token (15 minutes)\n%s\nBilling sender token (15 minutes)\n%s\n\nPress Ctrl-C to remove this demo.\n' "$CONSOLE_URL" "$DEMO_OPERATOR" "$DEMO_SENDER"
while sleep 60; do :; done
