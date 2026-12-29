"""Publish deterministic OpenAPI and Postman contracts from the active Smithy build."""
import argparse
import json
import re
from copy import deepcopy
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SCALA = ROOT / "scala-services"
OUT = ROOT / "docs/api"
MEDIA = "application/json; version=1.0"
AUTH = "smithy.api.httpBearerAuth"
SCOPE = {"transactionServiceName": "BillingService", "transactionGroupName": "InvoiceDemo"}
EVENT = dict(SCOPE, contractVersion="1.0", transactionUUID="d26bd635-3bf8-477c-a90b-c8729b1e596a",
             transactionTimestamp="2026-01-01T12:00:00Z", transactionStatus="FAILED",
             transactionPayload={"invoiceId": "INV-1001"})
EXAMPLES = {
    "TransactionEnvelope": EVENT,
    "CallbackDefinition": {"name": "InvoiceCallback", "endpoint": {"noop": {}}},
    "PolicyDefinition": dict(SCOPE, callbackId=EVENT["transactionUUID"], retryCount=3,
                             retryInterval={"fixed": {"intervalSeconds": 60}}),
    "SchedulerDefinition": {"name": "InvoiceScheduler"},
    "SchedulerPolicies": {"policies": [SCOPE]},
}


def sources():
    version = re.search(r'scalaVersion\s*:=\s*"([^"]+)"', (SCALA / "build.sbt").read_text())[1]
    managed = SCALA / f"target/out/jvm/scala-{version}/smithydef/resource_managed/main"
    for model in sorted((SCALA / "smithydef/src/main/smithy").glob("*.smithy")):
        text = model.read_text()
        namespace = re.search(r"^namespace (\S+)", text, re.M)[1]
        for service in re.findall(r"^service (\w+)", text, re.M):
            path = managed / f"{namespace}.{service}.json"
            if not path.exists():
                raise SystemExit(f"Missing {path}. Run make openapi.")
            yield json.loads(path.read_text())


def normalize(value):
    # Smithy emits union alternatives in hash iteration order.
    if isinstance(value, dict):
        for key, child in value.items():
            normalize(child)
            if key in ("oneOf", "required") and isinstance(child, list):
                child.sort(key=lambda item: json.dumps(item, sort_keys=True))
    elif isinstance(value, list):
        for child in value:
            normalize(child)


def describe(op, method, path, api):
    receiver = api == "receiver"
    responses = op["responses"]
    name = op["operationId"]
    op["summary"] = re.sub(r"(?<!^)(?=[A-Z])", " ", name)
    if receiver:
        # Smithy models ResponseText as JSON. The HTTP adapter also emits plain text.
        for response in responses.values():
            content = response.get("content", {})
            if "application/json" in content:
                content["text/plain"] = deepcopy(content["application/json"])
        if name == "SubmitTransaction":
            responses["200"] = deepcopy(responses["202"])
            responses["200"]["description"] = "Existing transaction or success acknowledgment"
    if op.get("security") == []:
        return
    scope = "retryagain.submit with matching transactionServiceName" if receiver else "retryagain.manage"
    if path.startswith("/management/api-clients"):
        scope += " and client administration permission"
    if path.startswith("/management/users"):
        scope += " and user administration permission"
    op["description"] = (op.get("description", "") + f"\n\nRequires {scope}.").strip()
    responses.setdefault("401", {"description": "Missing or invalid bearer token"})
    responses.setdefault("403", {"description": "Insufficient permissions or service mismatch"})
    if method in ("post", "put"):
        op["description"] += f" Send Content-Type: {MEDIA} even for an empty body."
        responses["415"] = {"description": "Unsupported Content-Type or API version"}
        if "requestBody" in op:
            content = op["requestBody"]["content"]
            body = content.pop("application/json")
            content[MEDIA] = body
            schema = body["schema"].get("$ref", "").split("/")[-1]
            if schema in EXAMPLES:
                body["example"] = EXAMPLES[schema]


def build():
    specs = {}
    ids = set()
    for source in sources():
        service = source["info"]["title"]
        api = "receiver" if service == "ReceiverService" else "management"
        port = 8080 if api == "receiver" else 8081
        spec = specs.setdefault(api, {
            "openapi": source["openapi"],
            "info": {"title": "RetryAgain " + api.title(), "version": "1.0"},
            "servers": [{"url": f"http://127.0.0.1:{port}", "description": "Local Docker stack"}],
            "security": [{AUTH: []}], "paths": {},
            "components": {"securitySchemes": {AUTH: {"type": "http", "scheme": "bearer",
                                                       "bearerFormat": "JWT"}}, "schemas": {}},
        })
        if source["info"]["version"] != spec["info"]["version"] or source.get("security") != spec["security"]:
            raise ValueError(f"Review version or authorization for {service}")
        normalize(source)
        schemas = spec["components"]["schemas"]
        for key, schema in source["components"]["schemas"].items():
            if schemas.setdefault(key, schema) != schema:
                raise ValueError(f"Conflicting schema {key} in {service}")
        for path, methods in source["paths"].items():
            target = spec["paths"].setdefault(path, {})
            for method, op in methods.items():
                if method in target or op["operationId"] in ids:
                    raise ValueError(f"Duplicate operation {method} {path}")
                ids.add(op["operationId"])
                op["tags"] = [service]
                describe(op, method, path, api)
                target[method] = op
    return specs


def sample(schema, schemas):
    if "$ref" in schema:
        return sample(schemas[schema["$ref"].split("/")[-1]], schemas)
    if "oneOf" in schema:
        return sample(schema["oneOf"][0], schemas)
    if "enum" in schema:
        return schema["enum"][0]
    if schema.get("type") == "array":
        return [sample(schema["items"], schemas)]
    if schema.get("type") == "object":
        return {k: sample(schema["properties"][k], schemas) for k in schema.get("required", [])}
    return {"integer": 1, "number": 1, "boolean": False}.get(schema.get("type"), "replace-me")


def postman(specs):
    variables = {"senderToken": "", "operatorToken": "", "serviceName": "BillingService",
                 "groupName": "InvoiceDemo"}
    folders = []
    for api, spec in sorted(specs.items()):
        base = api + "Url"
        variables[base] = spec["servers"][0]["url"]
        token = "senderToken" if api == "receiver" else "operatorToken"
        items = []
        folders.append({"name": api.title(), "item": items})
        for path, methods in sorted(spec["paths"].items()):
            for method, op in sorted(methods.items()):
                url = "{{" + base + "}}" + path
                query = []
                for param in op.get("parameters", []):
                    key = param["name"]
                    if param["in"] == "path":
                        url = url.replace("{" + key + "}", "{{" + key + "}}")
                    elif param["in"] == "query" and param.get("required"):
                        query.append(key + "={{" + key + "}}")
                    else:
                        continue
                    variables.setdefault(key, "")
                if query:
                    url += "?" + "&".join(query)
                headers = []
                if op.get("security") != []:
                    headers.append({"key": "Authorization", "value": "Bearer {{" + token + "}}"})
                if method in ("post", "put"):
                    headers.append({"key": "Content-Type", "value": MEDIA})
                req = {"method": method.upper(), "url": url, "header": headers,
                       "description": op["description"] if "description" in op else op["summary"]}
                if "requestBody" in op:
                    media = op["requestBody"]["content"][MEDIA]
                    body = media.get("example") or sample(media["schema"], spec["components"]["schemas"])
                    req["body"] = {"mode": "raw", "raw": json.dumps(body, indent=2, sort_keys=True)}
                items.append({"name": op["operationId"], "request": req})
    return {"info": {"name": "RetryAgain", "schema":
            "https://schema.getpostman.com/json/collection/v2.1.0/collection.json"},
            "variable": [{"key": k, "value": v} for k, v in sorted(variables.items())], "item": folders}


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    specs = build()
    files = {f"{api}.openapi.json": spec for api, spec in specs.items()}
    files["retryagain.postman_collection.json"] = postman(specs)
    for name, data in files.items():
        content = json.dumps(data, indent=2, sort_keys=True) + "\n"
        path = OUT / name
        if args.check:
            if not path.exists() or path.read_text() != content:
                raise SystemExit(f"Stale {name}. Run make openapi and commit the results.")
        else:
            path.write_text(content)
            if name.endswith(".openapi.json"):
                (SCALA / "target" / name).write_text(content)
        print(name)


if __name__ == "__main__":
    main()
