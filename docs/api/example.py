"""Read local policies or run an opt-in synthetic transaction against local Docker."""
import argparse
from datetime import datetime, timezone
import getpass
import json
import os
from urllib.request import Request, urlopen
from uuid import uuid4

MEDIA = "application/json; version=1.0"


def request(port, token, path, body=None):
    port = int(os.getenv("MANAGEMENT_PORT" if port == 8081 else "RECEIVER_PORT", port))
    headers = {"Authorization": "Bearer " + token, "Accept": "application/json"}
    if body is not None:
        headers["Content-Type"] = MEDIA
    data = None if body is None else json.dumps(body).encode()
    req = Request(f"http://127.0.0.1:{port}{path}", data=data, headers=headers)
    with urlopen(req, timeout=10) as response:
        return json.load(response)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--demo", action="store_true", help="Create local callback, policy and transaction")
    args = parser.parse_args()
    operator = os.getenv("OPERATOR_TOKEN") or getpass.getpass("Operator token: ")
    if not args.demo:
        policies = request(8081, operator, "/management/policies")["policies"]
        for policy in policies:
            definition = policy["definition"]
            print(definition["transactionServiceName"], definition["transactionGroupName"])
        print(len(policies), "policies")
        return

    sender = os.getenv("SENDER_TOKEN") or getpass.getpass("BillingService sender token: ")
    uid = str(uuid4())
    group = "ApiDemo" + uid[:8]
    scope = dict(transactionServiceName="BillingService", transactionGroupName=group)
    callback = request(8081, operator, "/management/callbacks", {"name": group, "endpoint": {"noop": {}}})
    request(8081, operator, "/management/policies", dict(
        scope, callbackId=callback["id"], retryCount=3, retryInterval={"fixed": {"intervalSeconds": 60}}))
    print("Created", group, uid)
    event = dict(scope, contractVersion="1.0", transactionUUID=uid, transactionStatus="FAILED",
                 transactionTimestamp=datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
                 transactionPayload={"invoiceId": "INV-1001"})
    print(request(8080, sender, "/transactions", event))
    # Simulate business recovery. Real clients acknowledge only after successful processing.
    success = dict(event, transactionStatus="SUCCESS")
    del success["transactionPayload"]
    print(request(8080, sender, "/transactions", success))
    detail = request(8081, operator, f"/management/recovery/BillingService/{group}/transactions/{uid}")
    if detail["transaction"]["state"] != "RESOLVED":
        raise RuntimeError("Expected a resolved transaction")
    print("Verified RESOLVED via management API")


if __name__ == "__main__":
    main()
