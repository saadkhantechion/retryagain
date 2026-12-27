"""Synthetic receiver client and callback recorder for tenant-recovery-demo."""
import datetime
import http.server
import json
import os
import sys
import urllib.request
import uuid

ids = [str(uuid.UUID(int=n)) for n in (101, 102)]
tenants = ("default", "acme")
received = []


class Sink(http.server.BaseHTTPRequestHandler):
    def do_POST(self):
        body = self.rfile.read(int(self.headers["Content-Length"])).decode()
        received.append([self.path, self.headers.get("X-Transaction-UUID"),
                         body, self.headers.get("Idempotency-Key")])
        self.send_response(200)
        self.end_headers()

    def do_GET(self):
        self.send_response(200)
        self.end_headers()
        self.wfile.write(json.dumps(received).encode())


def submit(tenant, tx, success=False):
    token = os.environ["DEMO_SENDER" if tenant == "default" else "DEMO_SECOND_SENDER"]
    event = dict(contractVersion="1.0", transactionServiceName="Billing",
                 transactionGroupName="Invoices", transactionUUID=tx,
                 transactionStatus="SUCCESS" if success else "FAILED",
                 transactionTimestamp=datetime.datetime.now(datetime.UTC).strftime("%Y-%m-%dT%H:%M:%SZ"))
    if not success:
        event["transactionPayload"] = tenant + "/" + tx
    req = urllib.request.Request("http://api:8080/transactions", json.dumps(event).encode(),
                                 {"Host": tenant + ".retryagain.test", "Authorization": "Bearer " + token,
                                  "Content-Type": "application/json; version=1.0", "Accept": "text/plain"})
    with urllib.request.urlopen(req, timeout=10) as response:
        assert response.status == (200 if success else 202)
        assert response.read().decode() == ("RESOLVED" if success else "PENDING")


match sys.argv[1]:
    case "serve":
        http.server.HTTPServer(("", 8000), Sink).serve_forever()
    case "submit":
        for tenant in tenants:
            for tx in ids:
                submit(tenant, tx)
    case "resolve":
        submit("default", ids[0], True)
    case "verify":
        with urllib.request.urlopen("http://localhost:8000/", timeout=5) as response:
            calls = json.load(response)
        expected = [["/" + tenant, tx, tenant + "/" + tx] for tenant in tenants for tx in ids
                    if (tenant, tx) != ("default", ids[0])]
        assert sorted(row[:3] for row in calls) == sorted(expected), calls
        assert len({uuid.UUID(row[3]) for row in calls}) == len(expected)
        print("Three tenant-matched callbacks with distinct idempotency keys")
    case _:
        raise ValueError("Unknown check")
