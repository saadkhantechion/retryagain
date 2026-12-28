"""Read-only post-deployment checks for a RetryAgain AWS pilot."""
import json
import re
import subprocess
import sys
import urllib.error
import urllib.request
from urllib.parse import urljoin, urlparse


def aws(*args):
    return json.loads(subprocess.check_output(["aws", *args, "--output", "json"]))


def check(url, expected):
    try:
        with urllib.request.urlopen(url, timeout=20) as response:
            code, data = response.status, response.read()
    except urllib.error.HTTPError as exc:
        code, data = exc.code, b""
    print(urlparse(url).path, code)
    if code != expected:
        sys.exit(f"Expected HTTP {expected} on {urlparse(url).path}")
    return data


def main():
    name = sys.argv[1]
    stack = aws("cloudformation", "describe-stacks", "--stack-name", name)["Stacks"][0]
    outputs = {v["OutputKey"]: v["OutputValue"] for v in stack["Outputs"]}
    origin = outputs["ConsoleUrl"]
    print(stack["StackStatus"], origin)
    cluster = outputs["ClusterName"]
    services = [v for k, v in outputs.items() if k.endswith("ServiceName")]
    if not services:
        sys.exit("No ECS service outputs found")
    status = aws("ecs", "describe-services", "--cluster", cluster, "--services", *services)
    if status["failures"]:
        sys.exit("One or more services could not be inspected")
    ready = True
    for svc in status["services"]:
        print(svc["serviceName"], svc["runningCount"], "/", svc["desiredCount"])
        ready &= svc["runningCount"] == svc["desiredCount"] > 0
        ready &= all(d["rolloutState"] == "COMPLETED" for d in svc["deployments"])
    if not ready:
        sys.exit("ECS services are still starting or stopped")
    html = check(origin, 200).decode()
    assets = re.findall(r'(?:src|href)="(/assets/[^"]+)"', html)
    if not assets or "RetryAgain" not in html:
        sys.exit("Unexpected console page")
    for asset in assets:
        check(urljoin(origin, asset), 200)
    config = json.loads(check(urljoin(origin, "management/login"), 200))
    app = aws("cognito-idp", "describe-user-pool-client", "--user-pool-id",
              outputs["UserPoolId"], "--client-id", config["clientId"])["UserPoolClient"]
    if origin not in app["CallbackURLs"] or origin not in app["LogoutURLs"]:
        sys.exit("Cognito redirect mismatch")
    check(urljoin(origin, "management/dashboard"), 401)
    print("Console assets, Cognito redirects and dashboard authentication verified")


if __name__ == "__main__":
    main()
