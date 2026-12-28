"""Local HTTP callback simulator. Accept opaque retry bodies and acknowledge the original UUID."""
import base64
import datetime
import json
import os
import sys
import uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.error import HTTPError
from urllib.parse import unquote
from urllib.request import Request, urlopen

SERVICE = os.environ.get("LOCAL_SENDER_SERVICE", "BillingService")
CREDENTIAL = Path("/credentials") / (uuid.uuid5(uuid.NAMESPACE_URL, SERVICE).hex + ".basic")
JSON = "application/json; version=1.0"


def post(url, data, auth, content_type=JSON):
    headers = {"Authorization": auth, "Content-Type": content_type}
    with urlopen(Request(url, data, headers), timeout=3) as response:
        return response.read()


def register():
    # Called once per demo service via docker exec. Never persist the operator token.
    operator = sys.stdin.read().strip()
    if CREDENTIAL.exists():
        return
    client = "retry-callback-" + uuid.uuid4().hex[:12]
    body = json.dumps(dict(clientId=client, transactionServiceName=SERVICE)).encode()
    secret = json.loads(post("http://management:8081/management/api-clients", body,
                             "Bearer " + operator))["clientSecret"]
    basic = base64.b64encode(f"{client}:{secret}".encode())
    tmp = CREDENTIAL.with_suffix(".tmp")
    tmp.write_bytes(basic)
    tmp.chmod(0o400)
    os.chown(tmp, 1000, 1000)
    tmp.replace(CREDENTIAL)
    print("Registered callback client", client, "for", SERVICE)


def acknowledge(reference, group):
    auth = "Basic " + CREDENTIAL.read_text()
    token = json.loads(post("http://local-issuer:8082/oauth/token", b"grant_type=client_credentials",
                            auth, "application/x-www-form-urlencoded"))["access_token"]
    body = dict(contractVersion="1.0", transactionUUID=reference, transactionServiceName=SERVICE,
                transactionGroupName=group, transactionStatus="SUCCESS",
                transactionTimestamp=datetime.datetime.now(datetime.timezone.utc).isoformat().replace("+00:00", "Z"))
    return post("http://retry-receiver:8080/transactions", json.dumps(body).encode(),
                "Bearer " + token) == b"RESOLVED"


class Callback(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass  # Do not log request bodies, URLs or credentials.

    def do_HEAD(self):
        self.finish_request(204 if self.path in ("/health", "/retry") else 404)

    def do_GET(self):
        self.finish_request(204 if self.path == "/health" else 404)

    def finish_request(self, status):
        self.send_response(status)
        self.end_headers()

    def do_POST(self):
        if self.path != "/retry":
            return self.finish_request(404)
        try:
            reference = str(uuid.UUID(self.headers.get("X-Transaction-UUID", "")))
            service = unquote(self.headers.get("X-Transaction-Service", ""), errors="strict")
            group = unquote(self.headers.get("X-Transaction-Group", ""), errors="strict")
            size = int(self.headers.get("Content-Length", "-1"))
            if not group.strip() or size < 0 or self.headers.get("Transfer-Encoding"):
                return self.finish_request(400)
        except (TypeError, ValueError, AttributeError):
            return self.finish_request(400)
        if service != SERVICE:
            return self.finish_request(403)
        if size > 1024 * 1024:
            return self.finish_request(413)
        self.connection.settimeout(5)
        try:
            if len(self.rfile.read(size)) != size:
                return self.finish_request(400)
            resolved = acknowledge(reference, group)
        except HTTPError as error:
            print(reference, "Upstream HTTP", error.code)
            return self.finish_request(502)
        except (OSError, ValueError, KeyError):
            print(reference, "Unable to confirm acknowledgment")
            return self.finish_request(502)
        print(reference, size, "bytes", "RESOLVED" if resolved else "unexpected receiver response")
        self.finish_request(204 if resolved else 502)


if __name__ == "__main__":
    if sys.argv[1:] == ["register"]:
        register()
    else:
        ThreadingHTTPServer(("0.0.0.0", 8080), Callback).serve_forever()
