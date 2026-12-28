#!/usr/bin/env bash
# Exercise real TLS and OAuth client credentials using disposable local fixtures.
set -euo pipefail
cd "$(dirname "$0")/../scala-services"
source ../scripts/demo-auth.sh
export COMPOSE_PROJECT_NAME="callbackauth-$(uuidgen | tr '[:upper:]' '[:lower:]')"
export MANAGEMENT_PORT=0
fixture=$(mktemp -d)
export CALLBACK_FIXTURE="$fixture"
stack() { docker compose -f compose.yaml -f "$fixture/probe.yaml" --profile management --profile executor "$@"; }
cleanup() {
  result=$?
  if (( result )); then stack logs --tail 15 kafka management || true; fi
  stack down -v || result=1
  rm -f "$fixture"/{tls.conf,key.pem,cert.pem,broker.p12,trust.p12,callbacks.conf,probe.yaml}
  rmdir "$fixture"
  exit "$result"
}
trap cleanup EXIT
cat >"$fixture/tls.conf" <<'TLS'
[req]
distinguished_name=dn
x509_extensions=extensions
prompt=no
[dn]
CN=sink
[extensions]
subjectAltName=DNS:sink,DNS:kafka
TLS
openssl req -x509 -newkey rsa:2048 -nodes -days 1 -config "$fixture/tls.conf" \
  -keyout "$fixture/key.pem" -out "$fixture/cert.pem" 2>/dev/null
keytool -importcert -noprompt -alias sink -keystore "$fixture/trust.p12" \
  -storetype PKCS12 -storepass changeit -file "$fixture/cert.pem"
openssl pkcs12 -export -in "$fixture/cert.pem" -inkey "$fixture/key.pem" -name broker \
  -out "$fixture/broker.p12" -passout pass:changeit
chmod 644 "$fixture/trust.p12" "$fixture/broker.p12"
cat >"$fixture/callbacks.conf" <<'HOCON'
http {
  oauth { type=oauth2, url="https://sink:8443/oauth", tokenUrl="https://sink:8443/token", clientId=user, clientSecret=secret, scope="retry.write" }
  basic { type=basic, url="https://sink:8443/basic", username=user, password=secret }
  bearer { type=bearer, url="https://sink:8443/bearer", token=synthetic }
  key { type=apiKey, url="https://sink:8443/key", header=X-Key, value=synthetic }
  custom { type=headers, url="https://sink:8443/custom", headers={ X-Key=synthetic, X-Site=west } }
}
kafkaAuth {
  broker {type=PLAIN, bootstrapServers="kafka:9093", username=test, password=synthetic}
  sha256 {type="SCRAM-SHA-256", bootstrapServers="kafka:9093", username=test, password=synthetic}
  sha512 {type="SCRAM-SHA-512", bootstrapServers="kafka:9093", username=test, password=synthetic}
}
HOCON
cat >"$fixture/probe.yaml" <<'COMPOSE'
services:
  kafka:
    volumes:
      - "${CALLBACK_FIXTURE}/broker.p12:/tmp/broker.p12:ro"
    environment:
      KAFKA_CONTROLLER_QUORUM_VOTERS: 1@kafka:9094
      KAFKA_LISTENERS: PLAINTEXT://:9092,CONTROLLER://:9094,SECURE://:9093
      KAFKA_ADVERTISED_LISTENERS: PLAINTEXT://kafka:9092,SECURE://kafka:9093
      KAFKA_LISTENER_SECURITY_PROTOCOL_MAP: CONTROLLER:PLAINTEXT,PLAINTEXT:PLAINTEXT,SECURE:SASL_SSL
      KAFKA_LISTENER_NAME_SECURE_SSL_KEYSTORE_TYPE: PKCS12
      KAFKA_LISTENER_NAME_SECURE_SSL_KEYSTORE_LOCATION: /tmp/broker.p12
      KAFKA_LISTENER_NAME_SECURE_SSL_KEYSTORE_PASSWORD: changeit
      KAFKA_LISTENER_NAME_SECURE_SSL_KEY_PASSWORD: changeit
      KAFKA_SASL_ENABLED_MECHANISMS: PLAIN,SCRAM-SHA-256,SCRAM-SHA-512
      KAFKA_LISTENER_NAME_SECURE_PLAIN_SASL_JAAS_CONFIG: 'org.apache.kafka.common.security.plain.PlainLoginModule required user_test="synthetic";'
      KAFKA_LISTENER_NAME_SECURE_SCRAM___SHA___256_SASL_JAAS_CONFIG: 'org.apache.kafka.common.security.scram.ScramLoginModule required;'
      KAFKA_LISTENER_NAME_SECURE_SCRAM___SHA___512_SASL_JAAS_CONFIG: 'org.apache.kafka.common.security.scram.ScramLoginModule required;'
  management:
    volumes:
      - "${CALLBACK_FIXTURE}/callbacks.conf:/etc/retryagain/callbacks.conf:ro"
      - "${CALLBACK_FIXTURE}/trust.p12:/etc/retryagain/trust.p12:ro"
    environment:
      JAVA_TOOL_OPTIONS: "-Djavax.net.ssl.trustStore=/etc/retryagain/trust.p12 -Djavax.net.ssl.trustStorePassword=changeit"
  sink:
    image: python:3.13-alpine
    volumes:
      - "${CALLBACK_FIXTURE}/cert.pem:/cert.pem:ro"
      - "${CALLBACK_FIXTURE}/key.pem:/key.pem:ro"
    command:
      - python
      - -c
      - |
        import ssl, http.server
        basic = "Basic dXNlcjpzZWNyZXQ="
        class Sink(http.server.BaseHTTPRequestHandler):
            def do_POST(self):
                assert self.path == "/token"
                assert self.headers["Authorization"] == basic
                assert self.rfile.read(int(self.headers["Content-Length"])) == b"grant_type=client_credentials&scope=retry.write"
                self.send_response(200)
                self.end_headers()
                self.wfile.write(b'{"access_token":"local-access","token_type":"Bearer"}')
            def do_HEAD(self):
                valid = {
                    "/basic": self.headers["Authorization"] == basic,
                    "/oauth": self.headers["Authorization"] == "Bearer local-access",
                    "/bearer": self.headers["Authorization"] == "Bearer synthetic",
                    "/key": self.headers["X-Key"] == "synthetic",
                    "/custom": self.headers["X-Key"] == "synthetic" and self.headers["X-Site"] == "west",
                }
                self.send_response(204 if valid[self.path] else 401)
                self.end_headers()
        server = http.server.HTTPServer(("",8443),Sink)
        context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        context.load_cert_chain("/cert.pem","/key.pem")
        server.socket = context.wrap_socket(server.socket,server_side=True)
        server.serve_forever()
COMPOSE
stack up -d --wait --wait-timeout 120 management sink kafka
stack exec -T kafka /opt/kafka/bin/kafka-topics.sh --bootstrap-server kafka:9092 --create --topic auth-test --partitions 1 --replication-factor 1
for algorithm in SCRAM-SHA-256 SCRAM-SHA-512; do
  stack exec -T kafka /opt/kafka/bin/kafka-configs.sh --bootstrap-server kafka:9092 --alter --entity-type users --entity-name test \
    --add-config "$algorithm=[password=synthetic]"
done
export PROBE_ADDRESS="$(stack port management 8081)"
python3 - <<'CHECK'
import os, urllib.request, json
def request(path, method="GET", body=None):
    url = "http://" + os.environ["PROBE_ADDRESS"] + "/management/" + path
    headers = {"Authorization":"Bearer "+os.environ["DEMO_OPERATOR"], "Content-Type":"application/json; version=1.0"}
    req = urllib.request.Request(url, json.dumps(body).encode() if body else None, headers, method=method)
    with urllib.request.urlopen(req, timeout=25) as response:
        return json.load(response)
catalog = request("callback-credentials")["credentials"]
assert {item["alias"] for item in catalog} == {"oauth","basic","bearer","key","custom","broker","sha256","sha512"}
for item in catalog:
    assert set(item) == {"alias","transport","mechanism"}
    ref = item["alias"]
    endpoint = {"http":{"authRef":ref, "url":"https://sink:8443/"+ref}}
    if item["transport"] == "kafka":
        endpoint = {"kafka":{"authRef":ref, "bootstrapServers":"kafka:9093", "securityProtocol":"SASL_SSL", "topic":"auth-test"}}
    saved = request("callbacks","POST",{"name":ref,"endpoint":endpoint})
    result = request("callbacks/"+saved["id"]+"/test","POST")
    assert result["connected"], (ref, result)
    print(ref, result["detail"])
CHECK
