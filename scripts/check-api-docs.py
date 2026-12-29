"""Offline acceptance checks for the published integration kit."""
import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DOCS = ROOT / "docs/api"
MEDIA = "application/json; version=1.0"


def read(name):
    return json.loads((DOCS / name).read_text())


def check():
    collection = read("retryagain.postman_collection.json")
    variables = {v["key"]: v["value"] for v in collection["variable"]}
    assert variables["senderToken"] == variables["operatorToken"] == ""
    items = [i for folder in collection["item"] for i in folder["item"]]
    requests = {i["name"]: i["request"] for i in items}
    assert len(requests) == len(items)
    public = []
    routes = set()
    for api in ("receiver", "management"):
        spec = read(api + ".openapi.json")
        assert spec["security"] == [{"smithy.api.httpBearerAuth": []}]
        assert variables[api + "Url"] == spec["servers"][0]["url"]
        for path, methods in spec["paths"].items():
            for method, op in methods.items():
                routes.add((method.upper(), path))
                req = requests.pop(op["operationId"])
                assert req["method"] == method.upper()
                url = "{{" + api + "Url}}" + path.replace("{", "{{").replace("}", "}}")
                assert req["url"].split("?")[0] == url
                assert set(re.findall(r"{{(\w+)}}", req["url"])) <= variables.keys()
                headers = {h["key"]: h["value"] for h in req["header"]}
                if op.get("security") == []:
                    public.append((method, path))
                    assert "Authorization" not in headers
                else:
                    token = "senderToken" if api == "receiver" else "operatorToken"
                    assert headers["Authorization"] == "Bearer {{" + token + "}}"
                    assert {"401", "403"} <= op["responses"].keys()
                if method in ("post", "put"):
                    assert headers["Content-Type"] == MEDIA and "415" in op["responses"]
                if "requestBody" in op:
                    ref = op["requestBody"]["content"][MEDIA]["schema"]["$ref"]
                    schema = spec["components"]["schemas"][ref.split("/")[-1]]
                    body = json.loads(req["body"]["raw"])
                    assert set(schema.get("required", [])) <= body.keys()
    assert not requests and public == [("get", "/health")]
    models = (ROOT / "scala-services/smithydef/src/main/smithy").glob("*.smithy")
    declared = [pair for model in models for pair in re.findall(
        r'@http\(\s*method:\s*"(\w+)",\s*uri:\s*"([^"]+)"', model.read_text())]
    assert sorted(routes) == sorted(declared), "Smithy and OpenAPI routes differ"
    receiver = read("receiver.openapi.json")["paths"]
    for path in ("/transactions", "/transactions/kafka"):
        responses = receiver[path]["post"]["responses"]
        assert {"text/plain", "application/json"} <= responses["202"]["content"].keys()
        assert ("200" in responses) == (path == "/transactions")
    print(f"Verified {len(routes)} Smithy routes, OpenAPI operations and Postman requests")


if __name__ == "__main__":
    check()
