"""Run only from check-clients.sh in a disposable project. Never print credentials."""
import base64
import datetime
import json
import os
import subprocess
import time
import urllib.error
import urllib.request
import uuid

url = os.environ["CONSOLE_URL"]
assert url.startswith("http://127.0.0.1:")
operator = os.environ["DEMO_OPERATOR"]
path = "/management/api-clients"
client = "billing-app"


def call(route, expected, data=None, auth="Bearer " + operator):
    form = isinstance(data, bytes)
    headers = {"Authorization": auth, "Content-Type": "application/x-www-form-urlencoded" if form
               else ("application/json" if route == "/local/test-token" else "application/json; version=1.0")}
    body = data if data is None or form else json.dumps(data).encode()
    try:
        response = urllib.request.urlopen(urllib.request.Request(url + route, body, headers), timeout=10)
    except urllib.error.HTTPError as exc:
        response = exc
    with response:
        assert response.status == expected, (route, response.status, expected)
        if expected >= 400 or route == "/transactions":
            return None
        assert "no-store" in response.headers.get("Cache-Control", "")
        return json.load(response)


def token(secret, expected=200):
    auth = base64.b64encode((client + ":" + secret).encode()).decode()
    result = call("/oauth/token", expected, b"grant_type=client_credentials", "Basic " + auth)
    if result:
        assert result["scope"] == "retryagain.submit"
        return result["access_token"]


def submit(jwt, group, service="BillingService", expected=202):
    body = dict(transactionServiceName=service, transactionGroupName=group, transactionUUID=str(uuid.uuid4()),
                contractVersion="1.0", transactionStatus="FAILED", transactionPayload="opaque",
                transactionTimestamp=datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"))
    call("/transactions", expected, body, "Bearer " + jwt)


def change(action, revision, expected=200):
    return call(path + "/" + client, expected, dict(action=action, revision=revision))


registration = dict(clientId=client, transactionServiceName="BillingService")
test_token = call("/local/test-token", 200, {"transactionServiceName":"BillingService"})["token"]
submit(test_token, "Invoices")
old = call(path, 201, registration)["clientSecret"]
call(path, 409, registration)
generated = call("/local/test-token", 200, {"clientId": client, "transactionServiceName": "Orders"})
assert generated["transactionServiceName"] == "BillingService"
submit(generated["token"], "Invoices")
first = token(old)
submit(first, "Invoices")
submit(first, "Refunds")
submit(first, "Invoices", "Orders", 403)
call(path, 403, auth="Bearer " + first)
print("Two policies authorized, cross-service and management access denied")
new = change("ROTATE", 1)["clientSecret"]
change("DISABLE", 1, 409)
assert token(old) != first
assert token(new)
change("RETIRE", 2)
token(old, 401)
change("DISABLE", 3)
token(new, 401)
call("/local/test-token", 403, {"clientId": client})
change("ENABLE", 4)
print("Secret overlap, stale revision, retirement and disable verified")
subprocess.run(["docker", "compose", "-f", "../local-compose.yaml", "kill", "-s", "SIGUSR2",
                "local-issuer"], cwd="scala-services", check=True)
time.sleep(6)
renewed = token(new)
assert first.split(".")[0] != renewed.split(".")[0]
submit(renewed, "Refunds")
submit(first, "Invoices")
listing = call(path, 200)
assert next(c for c in listing["clients"] if c["clientId"] == client)["lastIssuedAt"]
assert old not in json.dumps(listing) and new not in json.dumps(listing)
assert [e["action"] for e in listing["events"] if e["clientId"] == client] == ["ENABLE","DISABLE","RETIRE","ROTATE","GENERATE_TOKEN","REGISTER"]
assert all(e["actor"] == "demo" for e in listing["events"])
print("Signing key rotation, old token overlap, renewal, audit and secret omission verified")
