"""Check the extracted internal release before CDK or Docker creates more files."""
import json
import sys
from pathlib import Path

version = sys.argv[1]
if Path("VERSION").read_text().strip() != version:
    sys.exit("Wrong release version")
expected = {"receiver", "management", "bulk-retry-worker", "kafka-receiver", "executor", "scheduler", "archive", "migrator"}
if {p.name for p in Path("images").iterdir()} != expected:
    sys.exit("Unexpected image set")
manifest = {line.split("  ", 1)[1] for line in Path("SHA256SUMS").read_text().splitlines()}
for path in Path(".").rglob("*"):
    if path.is_symlink() or path.name.startswith(".env") or path.name.endswith((".local.json", ".pem", ".key", ".dump")):
        sys.exit(f"Private file or symbolic link in package: {path}")
    if path.is_file() and path != Path("SHA256SUMS") and str(path) not in manifest:
        sys.exit(f"Unlisted file: {path}")
bom = json.loads(Path("sbom.cdx.json").read_text())
if bom.get("bomFormat") != "CycloneDX" or not bom.get("components"):
    sys.exit("Missing component inventory")
for file in ("LICENSE", "REDISTRIBUTION.md", "license-review.txt", "retry-console/dist/index.html"):
    if not Path(file).is_file():
        sys.exit(f"Missing {file}")
print(f"Verified {version}, {len(manifest)} files and {len(bom['components'])} components")
