"""Copy a short-lived pilot sender token without printing credentials."""
import base64
import os
from pathlib import Path
import json
import subprocess
import sys
import urllib.parse
import urllib.request
from urllib.error import HTTPError, URLError


def aws(*args):
    return json.loads(subprocess.check_output(
        ["aws", *args, "--region", "us-east-1", "--output", "json", "--no-cli-pager"]
    ))


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args):
        return None


def main():
    pod = os.environ.get("POD_NAME")
    if not pod:
        sys.exit("Set POD_NAME.")
    config = json.loads((Path(__file__).resolve().parents[1] / "cdk/config.json").read_text())
    login = config["runtime"]["auth"].get("managedPool")
    if not login or login["service"] != "BillingService":
        sys.exit("Expected the managed BillingService pilot.")
    account = aws("sts", "get-caller-identity")["Account"]
    domain = f"qtxl-{pod}-rt-{login['prefix']}-{account}"
    stack = aws("cloudformation", "describe-stacks", "--stack-name",
                f"qtxl-{pod}-runtime")["Stacks"][0]
    out = {o["OutputKey"]: o["OutputValue"] for o in stack["Outputs"]}
    pool, client, url = out["UserPoolId"], out["SenderClientId"], out["TokenEndpoint"]
    if url != f"https://{domain}.auth.us-east-1.amazoncognito.com/oauth2/token":
        sys.exit("Unexpected pilot issuer.")
    app = aws("cognito-idp", "describe-user-pool-client", "--user-pool-id", pool,
              "--client-id", client)["UserPoolClient"]
    if app["ClientName"] != f"qtxl-{pod}-rt-senderclient":
        sys.exit("Unexpected sender service.")
    auth = base64.b64encode((client + ":" + app["ClientSecret"]).encode()).decode()
    body = urllib.parse.urlencode({"grant_type": "client_credentials",
                                   "scope": "retryagain/submit"}).encode()
    request = urllib.request.Request(url, data=body, headers={"Authorization": "Basic " + auth})
    with urllib.request.build_opener(NoRedirect()).open(request, timeout=15) as response:
        result = json.load(response)
    payload = result["access_token"].split(".")[1]
    claims = json.loads(base64.urlsafe_b64decode(payload + "=" * (-len(payload) % 4)))
    if claims.get("client_id") != client or "retryagain/submit" not in claims.get("scope", "").split():
        sys.exit("Cognito did not return a sender token with the expected scope.")
    subprocess.run(["pbcopy"], input=result["access_token"].encode(), check=True)
    print("BillingService sender token copied. Valid for", result["expires_in"] // 60, "minutes.")


if __name__ == "__main__":
    try:
        main()
    except HTTPError as error:
        sys.exit(f"Cognito returned HTTP {error.code}.")
    except (URLError, subprocess.CalledProcessError):
        sys.exit("Check your network and AWS profile session.")
