#!/usr/bin/env bash
cd "$(dirname "$0")/../scala-services" || exit 1
set -euo pipefail
export COMPOSE_PROJECT_NAME=advanced-$(uuidgen | tr '[:upper:]' '[:lower:]')
source ../scripts/demo-auth.sh
stack() { docker compose -f compose.yaml -f compose-recovery.yaml --profile scheduler --profile executor --profile management "$@"; }
trap 'stack down -v' EXIT
stack up -d --wait --wait-timeout 120 management api billing scheduler executor
stack exec -T billing python - <<'CHECK'
import datetime, uuid, sys,time
sys.path.insert(0,'/app')
from client import request, scope, wait_for_api
wait_for_api()
base="http://management:8081/management/"
callback=request(base+"callbacks",{"name":"Discard","endpoint":{"noop":{}}},201)
url=base+"schedulers/"+request(base+"schedulers",{"name":"Advanced"},201)["id"]
paths={}
for group,interval in [('Manual',{'manual':{}}),('Sequence',{'sequence':{'delaysSeconds':[1,2]}}),('Closed',{'fixed':{'intervalSeconds':1}})]:
    policy=dict(scope(group),callbackId=callback["id"],retryCount=2,retryInterval=interval)
    if group=='Closed':
        today=datetime.datetime.now(datetime.timezone.utc).date()
        policy['businessCalendar']=dict(timeZone="UTC",weekdays=[1,2,3,4,5,6,7],opensAt="09:00",closesAt="17:00",holidays=[str(today),str(today+datetime.timedelta(days=1))])
    request(base+"policies",policy,201)
    ref=str(uuid.uuid4())
    paths[group]=base+"recovery/Billing/"+group+"/transactions/"+ref
    event=dict(scope(group),transactionUUID=ref,contractVersion="1.0",transactionTimestamp="2026-01-01T10:00:00Z",transactionStatus="FAILED",transactionPayload="opaque")
    assert request("http://api:8080/transactions",event,202,text=True)==("MANUAL" if group=="Manual" else "PENDING")
request(url+"/policies",{"policies":[scope(g) for g in paths]},200,"PUT")
request(url+"/start",None,202)
def detail(group):
    return request(paths[group],None,200,'GET')
def expect(group,state,count):
    for _ in range(60):
        d=detail(group)
        if d["transaction"]["state"]==state and len(d["history"])==count:
            print(group,state,count,flush=True)
            return d["transaction"]
        time.sleep(1)
    raise AssertionError((group,d["transaction"]["state"],len(d["history"])))
expect("Sequence","EXHAUSTED",2)
manual=expect("Manual","MANUAL",0)
request(paths["Manual"]+"/replay",dict(reason="Release one",expectedRevision=manual["revision"]),202)
assert expect("Manual","MANUAL",1)["retryLimit"]==2
assert expect("Closed","PENDING",0)["due"].startswith(str(today+datetime.timedelta(days=2))+"T09:00")
print("Verified advanced policies")
CHECK
