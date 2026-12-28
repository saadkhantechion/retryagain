#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../scala-services"
export COMPOSE_PROJECT_NAME=alerts-$(uuidgen | tr '[:upper:]' '[:lower:]')
source ../scripts/demo-auth.sh
stack() {
  docker compose -f compose.yaml -f compose-recovery.yaml -f compose-alert-check.yaml --profile management "$@"
}
trap 'stack down -v' EXIT
stack up -d --wait --wait-timeout 120 management api billing alertsink
stack exec -T billing python - <<'CHECK'
import json, sys, time, uuid, urllib.request
sys.path.insert(0,"/app")
from client import request, scope, wait_for_api
wait_for_api()
base = "http://management:8081/management/"
def create(name):
    return request(base+"callbacks", {"name":name,"endpoint":{"http":{"url":"http://alertsink:8000/"+name}}},201)["id"]
def wait_for(count):
    for _ in range(60):
        events = request(base+"alert-events",None,200,"GET")["events"]
        if len(events)==count and all(e["status"]=="DELIVERED" for e in events):
            return events
        time.sleep(1)
    raise AssertionError([(e["message"]["kind"],e["status"]) for e in events])
target = scope("Invoices")
primary, secondary = create("primary"), create("secondary")
noop = request(base+"callbacks",{"name":"Discard","endpoint":{"noop":{}}},201)["id"]
request(base+"policies",dict(target,callbackId=noop,retryInterval={"manual":{}},retryCount=1),201)
rule = request(base+"alerts",dict(target,name="Unresolved invoices",metric="UNRESOLVED_SECONDS",threshold=1,
    callbackId=primary,enabled=True,escalationCallbackId=secondary,escalationAfterSeconds=3),201)
msg = dict(target,transactionUUID=str(uuid.uuid4()),contractVersion="1.0",transactionTimestamp="2026-01-01T10:00:00Z")
url = "http://api:8080/transactions"
assert request(url,dict(msg,transactionStatus="FAILED",transactionPayload="private-body"),202,text=True)=="MANUAL"
events=wait_for(2)
assert sorted(e["attempts"] for e in events)==[1,2]
assert request(url,dict(msg,transactionStatus="SUCCESS"),200,text=True)=="RESOLVED"
wait_for(4)
with urllib.request.urlopen("http://alertsink:8000/",timeout=5) as response:
    seen=json.load(response)
assert len(seen)==5 and len({e[3] for e in seen})==1
opens=[e for e in seen if e[1]=="OPEN"]
assert len(opens)==2 and opens[0]==opens[1] and opens[0][0]=="/primary"
assert sorted((e[0],e[1]) for e in seen if e[1]!="OPEN")==[
    ("/primary","RECOVERED"),("/secondary","ESCALATED"),("/secondary","RECOVERED")]
assert "openedAt" not in request(base+"alerts/"+rule["id"],None,200,"GET")
print("Verified HTTP routing, stable retry key after 503, escalation and recovery on both destinations")
CHECK
stack exec -T db psql -U postgres -Atc 'select count(*) from retryagain.retry_attempts' | grep -qx 0
