"""Exercise the console API routes against the running local Docker project."""
import datetime
import json
import argparse
import subprocess
import time
import urllib.parse
import urllib.request
import uuid


def compose(*args):
    return subprocess.check_output(["docker", "compose", "-f", "local-compose.yaml", *args], text=True).strip()


parser = argparse.ArgumentParser()
mode = parser.add_mutually_exclusive_group()
mode.add_argument("--http", action="store_true", help="Verify the Python HTTP callback")
mode.add_argument("--kafka",action="store_true",help="Verify console publishing and direct Kafka acknowledgment")
mode.add_argument("--bulk",action="store_true",help="Verify asynchronous bulk retries with a new no-op group")
args = parser.parse_args()
http = args.http
origin = "http://" + compose("port", "retry-console", "8080")
operator = compose("exec", "-T", "local-issuer", "cat", "/run/local/operator")
reference = str(uuid.uuid4())
name = ("Bulk" if args.bulk else "Kafka" if args.kafka else "Http" if http else "Noop") + reference[:8]
service = compose("exec", "-T", "retry-callback", "printenv", "LOCAL_SENDER_SERVICE") if http or args.kafka else "BillingService"
scope = dict(transactionServiceName=service, transactionGroupName=name)


def request(path, body=None, method="POST", token=operator):
    content_type = "application/json" if path.startswith("/local/") else "application/json; version=1.0"
    headers = {"Content-Type": content_type, "Authorization": "Bearer " + token}
    payload = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(origin + path, payload, headers, method=method)
    with urllib.request.urlopen(req, timeout=15) as response:
        raw = response.read().decode()
        return raw if not raw or path.startswith("/transactions") else json.loads(raw)


sender = request("/local/test-token", {"transactionServiceName": service})["token"]
endpoint = {"http": {"url": "http://retry-callback:8080/retry"}} if http else {"noop": {}}
callback = request("/management/callbacks", {"name": name, "endpoint": endpoint})
request("/management/policies", dict(scope, callbackId=callback["id"], retryCount=1 if args.bulk else 3,
                                     retryInterval={"fixed": {"intervalSeconds": 2}}))
scheduler = "/management/schedulers/" + request("/management/schedulers", {"name": name})["id"]
request(scheduler + "/policies", {"policies": [scope]}, "PUT")
event = dict(scope, contractVersion="1.0", transactionUUID=reference, transactionStatus="FAILED",
             transactionTimestamp=datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
             transactionPayload={"invoiceId": "INV-1001"} if http else "local no-op demo")
if args.bulk:
    for _ in range(4):
        assert request("/transactions", dict(event,transactionUUID=str(uuid.uuid4())), token=sender) == "PENDING"
    base = "/management/bulk-retries/"
    path = "/management/dashboard?" + urllib.parse.urlencode({"service":service,"group":name})
    def wait_for(probe):
        for _ in range(120):
            if probe():
                return
            time.sleep(0.25)
        raise RuntimeError("Timed out waiting for bulk retry")
    def queue(state, delay):
        filters = {"service":service,"group":name,"state":state}
        preview = request(base+"preview",dict(filters=filters,allMatching=True))
        assert preview["eligible"] == 4
        url = base+preview["previewId"]
        options = dict(reason="Local bulk retry verification",batchSize=2,delayMillis=delay)
        assert request(url+"/confirm",options)["operationId"] == preview["previewId"]
        assert request(url+"/confirm",options)["operationId"] == preview["previewId"]
        return url
    def operation():
        return request(url,method="GET")["operation"]
    def command(action):
        return request(url+"/control",dict(command=action,revision=operation()["revision"],reason="Verify "+action))
    url = queue("PENDING",5000)
    print(name,url)
    wait_for(lambda: operation()["processed"] == 2)
    assert command("PAUSE")["status"] == "PAUSED"
    assert command("RESUME")["status"] == "QUEUED"
    wait_for(lambda: operation()["status"] == "COMPLETED")
    assert operation()["scheduled"] == 4
    request(scheduler+"/start")
    wait_for(lambda: request(path,method="GET")["exhausted"] == 4)
    url = queue("EXHAUSTED",500)
    wait_for(lambda: operation()["status"] == "COMPLETED")
    assert operation()["scheduled"] == 4
    wait_for(lambda: sum(r["transaction"]["attempts"]==2 for r in request(path,method="GET")["rows"])==4)
    audit = request("/management/recovery/"+service+"/"+name+"/audit",method="GET")
    assert len(audit["entries"]) == 8
    print("Verified two batches, pause, resume, duplicate confirmation, four extra callbacks and eight audits",url)
    raise SystemExit(0)

if args.kafka:
    routes = compose("exec","-T","kafka-receiver","printenv","KAFKA_INGRESS_TOPICS")
    topics = json.loads(routes) if routes else {"retryagain.transactions.ingress": service}
    topic = next(t for t, allowed in topics.items() if allowed == service)
    detail = "/management/recovery/" + urllib.parse.quote(service,safe="") + "/" + name + "/transactions/" + reference
    def await_state(expected):
        for _ in range(60):
            try:
                result = request(detail,method="GET")["transaction"]
                if result["state"] == expected:
                    print(name,reference,expected)
                    return
            except urllib.error.HTTPError as err:
                if err.code != 404:
                    raise
            time.sleep(1)
        raise RuntimeError("Timed out awaiting " + expected)
    assert request("/transactions/kafka",event,token=sender) == "PUBLISHED"
    await_state("PENDING")
    request(scheduler + "/start")
    for _ in range(60):
        if request(detail,method="GET")["transaction"]["attempts"]:
            break
        time.sleep(1)
    else:
        raise RuntimeError("Scheduler did not deliver the callback")
    success = dict(event,transactionStatus="SUCCESS",transactionTimestamp=datetime.datetime.now(datetime.timezone.utc).isoformat())
    del success["transactionPayload"]
    line = f"{service}/{name}/{reference}\t" + json.dumps(success) + "\n"
    subprocess.run(["docker","compose","-f","local-compose.yaml","exec","-T","kafka",
        "/opt/kafka/bin/kafka-console-producer.sh","--bootstrap-server","localhost:9092",
        "--topic",topic,"--reader-property","parse.key=true","--sync"],input=line,text=True,check=True,timeout=45)
    await_state("RESOLVED")
    print("Verified Kafka ingestion and direct acknowledgment in the console at",origin)
    raise SystemExit(0)

assert request("/transactions", event, token=sender) == "PENDING"
print(name, reference, "PENDING")
request(scheduler + "/start")
service_path = urllib.parse.quote(service, safe="")
detail = "/management/recovery/" + service_path + "/" + name + "/transactions/" + reference
for _ in range(90):
    result = request(detail, method="GET")
    transaction = result["transaction"]
    if http and transaction["state"] == "RESOLVED" and result["history"][-1]["outcome"] == "DELIVERED":
        attempt, = result["history"]
        assert attempt["callbackType"] == "http" and attempt["httpStatus"] == 204
        assert transaction["status"] == "SUCCESS" and transaction["attempts"] == 1
        dashboard = request("/management/dashboard?service=" + service_path + "&group=" + name, method="GET")
        assert any(row["transaction"]["transactionUUID"] == reference and row["transaction"]["state"] == "RESOLVED"
                   and row["transaction"]["attempts"] == 1
                   for row in dashboard["rows"])
        print("Verified HTTP 204 and SUCCESS in the console at", origin)
        break
    if not http and transaction["state"] == "EXHAUSTED":
        assert transaction["attempts"] == 3 and len(result["history"]) == 3
        assert all(a["callbackType"] == "noop" and a["outcome"] == "DELIVERED" for a in result["history"])
        dashboard = request("/management/dashboard?service=" + service_path + "&group=" + name, method="GET")
        assert any(row["transaction"]["transactionUUID"] == reference for row in dashboard["rows"])
        print("Verified 3 no-op attempts and EXHAUSTED in the console at", origin)
        break
    time.sleep(1)
else:
    raise SystemExit("Retry timed out in state " + transaction["state"])
