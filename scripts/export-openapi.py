"""Export the receiver's wire contract after sbt smithydef/compile."""
from copy import deepcopy
import json
from pathlib import Path

target = Path(__file__).resolve().parents[1] / "scala-services" / "target"
files = list(target.glob("out/jvm/*/smithydef/resource_managed/main/retryagain.smithy.api.receiver.ReceiverService.json"))
if len(files) != 1:
    raise SystemExit("Run sbt ';clean;smithydef/compile' in scala-services first.")

spec = json.loads(files[0].read_text())
schemas = spec["components"]["schemas"]
# The simpleRestJson exporter assumes JSON even for @httpPayload text strings.
# Scope this correction to the two existing operations and their known outputs.
for path in spec["paths"].values():
    for operation in path.values():
        if operation["operationId"] not in {"Health", "SubmitTransaction"}:
            continue
        responses = operation["responses"]
        for response in responses.values():
            content = response["content"]
            if "application/json" in content:
                payload = content["application/json"]["schema"]["$ref"].split("/")[-1]
                if schemas[payload]["type"] != "string":
                    raise ValueError(f"Review new response schema {payload} before exporting")
                content["text/plain"] = deepcopy(content["application/json"])
        # @httpResponseCode permits the alternate success status on replay.
        if operation["operationId"] == "SubmitTransaction" and "200" not in responses:
            content = operation["requestBody"]["content"]
            content["application/json; version=1.0"] = content.pop("application/json")
            responses["401"] = {"description": "Missing or invalid access token"}
            responses["415"] = {"description": "Unsupported Content-Type or API version"}
            responses["200"] = deepcopy(responses["202"])
            responses["200"]["description"] = "Existing transaction or success acknowledgment"

output = target / "receiver.openapi.json"
output.write_text(json.dumps(spec, indent=2) + "\n")
print(output)
