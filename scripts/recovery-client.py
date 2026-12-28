"""Synthetic billing application for the isolated recovery check."""
import concurrent.futures
import collections
import datetime
import http.server
import json
import os
import socket
import sys
import threading
import time
import urllib.error
import urllib.request
import uuid

GROUPS = ("Before", "During", "Restart", "Timeout", "Expiry")
IDS = {group: str(uuid.uuid5(uuid.NAMESPACE_URL, "billing/" + group)) for group in GROUPS}
CALLS = collections.Counter()
LOCK = threading.Lock()


def request(url, body, expected, method="POST", text=False):
    headers = {"Content-Type": "application/json; version=1.0",
               "Accept": "text/plain" if text else "application/json"}
    token = os.environ["DEMO_SENDER" if url.startswith("http://api:8080/") else "DEMO_OPERATOR"]
    headers["Authorization"] = "Bearer " + token
    data = json.dumps(body).encode() if body is not None else b""
    req = urllib.request.Request(url, data=data, headers=headers, method=method)
    with urllib.request.urlopen(req, timeout=10) as response:
        content = response.read().decode()
        assert response.status == expected, (url, response.status, content)
        return content if text or not content else json.loads(content)


def scope(group):
    return {"transactionServiceName": "Billing", "transactionGroupName": group}


def report(group, success=False, replay=False):
    event = dict(scope(group), transactionUUID=IDS[group], contractVersion="1.0",
                 transactionStatus="SUCCESS" if success else "FAILED",
                 transactionTimestamp=datetime.datetime.now(datetime.UTC).strftime("%Y-%m-%dT%H:%M:%SZ"))
    event["transactionCorrelationId"] = "invoice-" + group
    if not success:
        # Preserve the exact original envelope across client and receiver process restarts.
        event["transactionTimestamp"] = "2026-01-01T10:00:00Z"
        event["transactionPayload"] = "synthetic invoice"
    resolved = success or replay
    receipt = request("http://api:8080/transactions", event, 200 if resolved else 202, text=True)
    assert receipt == ("RESOLVED" if resolved else "PENDING"), receipt
    print(group, event["transactionStatus"], receipt)


def wait_for_api():
    for _ in range(60):
        try:
            with socket.create_connection(("api", 8080), timeout=1):
                return
        except OSError:
            time.sleep(1)
    raise RuntimeError("Receiver did not start")


def register():
    wait_for_api()
    base = "http://management:8081/management/"
    for identity, status in [(None, 401), ("DEMO_SENDER", 403)]:
        headers = {} if not identity else {"Authorization": "Bearer " + os.environ[identity]}
        try:
            urllib.request.urlopen(urllib.request.Request(base+"callbacks", headers=headers), timeout=10)
        except urllib.error.HTTPError as exc:
            assert exc.code == status, exc.code
        else:
            raise AssertionError("Unauthorized management request succeeded")
    scheduler = request(base + "schedulers", {"name": "Billing"}, 201)
    url = base + "schedulers/" + scheduler["id"]
    for group in GROUPS:
        callback = request(base + "callbacks", {
            "name": group, "endpoint": {"http": {"url": "http://billing:8000/" + group}}
        }, 201)
        policy = dict(scope(group), callbackId=callback["id"], retryCount=1,
                      retryInterval={"fixed": {"intervalSeconds": 1}})
        if group == "Expiry":
            policy.update(retryExpirySeconds=1, retryInterval={"fixed": {"intervalSeconds": 60}})
        request(base + "policies", policy, 201)
    request(url + "/policies", {"policies": [scope(g) for g in GROUPS]}, 200, "PUT")
    for group in GROUPS:
        report(group)
    request(url + "/start", None, 202)


def operator_recovery():
    base = "http://management:8081/management/recovery/Billing/Timeout"
    tx = base + "/transactions/" + IDS["Timeout"]

    def get(path):
        return request(path, None, 200, "GET")

    def replay(revision, expected):
        try:
            request(tx + "/replay", {"expectedRevision": revision, "reason": "Billing repaired"}, 202)
        except urllib.error.HTTPError as exc:
            if expected != 409 or exc.code != expected:
                raise
        else:
            assert expected == 202

    matches = get(base + "/transactions?correlationId=invoice-Timeout")["transactions"]
    assert len(matches) == 1 and matches[0]["state"] == "EXHAUSTED"
    revision = matches[0]["revision"]
    request(base + "/pause", {"reason": "Investigate timeout"}, 204)
    assert get(tx)["transaction"]["paused"]
    replay(revision, 409)
    request(base + "/resume", {"reason": "Service healthy"}, 204)
    replay(revision, 202)
    for _ in range(60):
        detail = get(tx)
        if detail["transaction"]["state"] == "RESOLVED" and [a["outcome"] for a in detail["history"]] == ["TIMEOUT", "DELIVERED"]:
            break
        time.sleep(1)
    else:
        raise AssertionError("The granted attempt did not complete")
    replay(detail["transaction"]["revision"], 409)
    audit = get(base + "/audit")["entries"]
    assert [e["action"] for e in audit] == ["REPLAY", "RESUME", "PAUSE"]
    assert all(e["actor"] == "demo" for e in audit)
    with urllib.request.urlopen("http://localhost:8000/", timeout=5) as response:
        assert json.load(response) == {"During": 1, "Restart": 1, "Timeout": 2}
    print("Operator recovery verified: TIMEOUT then DELIVERED, resolved and audited")


def load():
    wait_for_api()

    def submit(index):
        event = dict(scope("Restart"), transactionUUID=str(uuid.uuid5(uuid.NAMESPACE_URL, f"load/{index}")),
                     transactionStatus="FAILED", contractVersion="1.0", transactionPayload="synthetic invoice",
                     transactionTimestamp=datetime.datetime.now(datetime.UTC).strftime("%Y-%m-%dT%H:%M:%SZ"))
        assert request("http://api:8080/transactions", event, 202, text=True) == "PENDING"

    start = time.monotonic()
    with concurrent.futures.ThreadPoolExecutor(max_workers=8) as workers:
        list(workers.map(submit, range(100)))
    elapsed = time.monotonic() - start
    print(f"100 accepted, 8 workers, {elapsed:.3f}s, {100/elapsed:.1f} registrations/s")


class Billing(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        with LOCK:
            data = json.dumps(CALLS).encode()
        self.send_response(200)
        self.end_headers()
        self.wfile.write(data)

    def do_POST(self):
        group = self.path.lstrip("/")
        with LOCK:
            CALLS[group] += 1
            number = CALLS[group]
        identifier = self.headers["X-Transaction-UUID"]
        if group == "Restart" and identifier != IDS[group]:
            assert identifier in {str(uuid.uuid5(uuid.NAMESPACE_URL, f"load/{i}")) for i in range(100)}
        else:
            assert identifier == IDS[group]
        uuid.UUID(self.headers["Idempotency-Key"])
        self.rfile.read(int(self.headers["Content-Length"]))
        if group == "During" or (group == "Timeout" and number == 2):
            report(group, success=True)
        if group == "Timeout" and number == 1:
            time.sleep(20)  # Exceed the real executor's 15-second HTTP deadline.
        self.send_response(200)
        self.end_headers()


if __name__ == "__main__":
    match sys.argv[1]:
        case "serve":
            http.server.ThreadingHTTPServer(("", 8000), Billing).serve_forever()
        case "load":
            load()
        case "metrics":
            print(json.dumps(request("http://management:8081/management/metrics", None, 200, "GET")))
        case "register":
            register()
        case "replay":
            wait_for_api()
            report(sys.argv[2], replay=True)
        case "success":
            wait_for_api()
            report(sys.argv[2], success=True)
        case "operators":
            operator_recovery()
        case "verify":
            with urllib.request.urlopen("http://localhost:8000/", timeout=5) as response:
                counts = json.load(response)
            assert counts == {"During": 1, "Restart": 1, "Timeout": 1}, counts
            print("Verified callback counts", counts)
