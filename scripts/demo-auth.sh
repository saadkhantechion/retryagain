# Source only from the isolated local demo. Never provision production credentials here.
# Keep the temporary signing key out of Compose and avoid printing the tokens.
set +x
unset RETRYAGAIN_AUTH_JWKS RETRYAGAIN_TENANT_DOMAIN
demo_auth_dir=$(mktemp -d)
trap 'rm -f "$demo_auth_dir/key.pem"; rmdir "$demo_auth_dir"' EXIT
openssl genrsa -out "$demo_auth_dir/key.pem" 2048 2>/dev/null
export RETRYAGAIN_AUTH_ISSUER=https://demo.invalid
export RETRYAGAIN_AUTH_AUDIENCE=retryagain-demo
RETRYAGAIN_AUTH_PUBLIC_KEY=$(openssl rsa -in "$demo_auth_dir/key.pem" -pubout -outform DER 2>/dev/null | openssl base64 -A)
export RETRYAGAIN_AUTH_PUBLIC_KEY
demo_token() {
  python3 - "$demo_auth_dir/key.pem" "$1" "${2:-Billing}" "${3:-00000000-0000-0000-0000-000000000001}" <<'PY'
import base64, json, subprocess, sys, time, uuid

def encode(data):
    return base64.urlsafe_b64encode(data).rstrip(b"=")

now = int(time.time())
claims = dict(tenantId=sys.argv[4], iss="https://demo.invalid", aud="retryagain-demo", sub="demo", client_id="billing-demo",
              jti=str(uuid.uuid4()), iat=now, exp=now+900, scope=sys.argv[2])
if claims["scope"] == "retryagain.submit":
    claims["transactionServiceName"] = sys.argv[3]
body = encode(b'{"alg":"RS256","typ":"at+jwt"}') + b"." + encode(json.dumps(claims).encode())
signature = subprocess.check_output(["openssl","dgst","-sha256","-sign",sys.argv[1]], input=body)
print((body+b"."+encode(signature)).decode())
PY
}
DEMO_SENDER=$(demo_token retryagain.submit "${LOCAL_SENDER_SERVICE:-Billing}")
DEMO_OPERATOR=$(demo_token retryagain.manage)
export DEMO_SENDER DEMO_OPERATOR
if [[ -n "${DEMO_SECOND_TENANT:-}" ]]; then
  DEMO_SECOND_SENDER=$(demo_token retryagain.submit "${LOCAL_SENDER_SERVICE:-Billing}" "$DEMO_SECOND_TENANT")
  export DEMO_SECOND_SENDER
fi
rm -f "$demo_auth_dir/key.pem"
rmdir "$demo_auth_dir"
trap - EXIT
