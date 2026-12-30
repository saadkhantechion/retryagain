"""Assemble the customer distribution only from allowlisted build outputs."""
import hashlib, json, re, shutil, sys
from pathlib import Path

root = Path(__file__).resolve().parents[1]
version, log, output = sys.argv[1:]
if not re.fullmatch(r'(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)(-[a-z0-9]+([.-][a-z0-9]+)*)?',version):
    sys.exit("Use VERSION=x.y.z[-prerelease]")
out = Path(output)
out.mkdir(parents=True)
shutil.copy2(root / 'LICENSE', out / 'LICENSE')
(out / "VERSION").write_text(version+"\n")
for name in ("retryagain", "init.sql","grants.sql"):
    shutil.copy2(root/"distribution"/name,out/name)
(out/"compose.yaml").write_text((root/"distribution/compose.yaml").read_text().replace("@VERSION@",version))
for name in ("migrator","archive","scheduler","executor","receiver","management","bulk-retry-worker","kafka-receiver"):
    stage, = [Path(line[7:]) for line in Path(log).read_text().splitlines()
              if line.startswith("[info] /") and line.endswith("/"+name+"-service/docker/stage")]
    dest = out/"images"/name
    dest.mkdir(parents=True)
    recipe = (stage/"Dockerfile").read_text()
    shutil.copy2(stage/"Dockerfile",dest)
    # Staging directories may contain stale layers from an earlier build.
    for part in re.findall(r'^COPY (\d+/opt) ',recipe,re.M):
        shutil.copytree(stage/part,dest/part)
    assert len(list(dest.glob("*/opt/docker/bin/retryagain-"+name))) == 1
    assert not list(dest.rglob("*.pem"))
shutil.copytree(root/"retry-console/dist",out/"retry-console/dist")
shutil.copy2(root/"retry-console/nginx.conf",out/"retry-console")
# Customer distribution contains only the OnPrem entry points.
for folder,pattern in (("common","*.ts"),("common","*.sh"),(".","*/src/app.ts"),(".","*/config/dev.json"),(".","*/config/prod.json"),(".","*/config/existing.example.json"),(".","runtime/config/cloudfront.example.json"),("runtime-contract","README.md")):
    for src in (root/"cdk"/folder).glob(pattern):
        dest=out/src.relative_to(root)
        dest.parent.mkdir(parents=True,exist_ok=True)
        shutil.copy2(src,dest)
for item in ("identity.ts","preflight.ts","MS21.md","cdk.json","package.json","package-lock.json","tsconfig.json","run.sh","runtime.md","README.md","kafka.md"):
    shutil.copy2(root/"cdk"/item,out/"cdk"/item)
for path in (out/"cdk/runtime/config").glob("*.json"):
    config=json.loads(path.read_text())
    for service in [*config["services"].values(),config["migration"]]:
        service["imageTag"]=version
    path.write_text(json.dumps(config,indent=2)+"\n")
for item in ("Makefile","README.md","REDISTRIBUTION.md"):
    shutil.copy2(root/"distribution"/item,out/item)
shutil.copy2(root/"docs/authentication.md",out/"authentication.md")
shutil.copytree(root/"distribution/notices",out/"notices")
import subprocess
subprocess.run([sys.executable, str(root/"distribution/inventory.py"),str(out)],check=True)
paths=sorted(p for p in out.rglob("*") if p.is_file())
with (out/"SHA256SUMS").open("w") as manifest:
    for path in paths:
        if path.is_symlink() or path.name.startswith(".env") or path.suffix in (".key",".pem",".dump"):
            sys.exit(f"Unexpected file {path}")
        print(hashlib.sha256(path.read_bytes()).hexdigest(), path.relative_to(out),sep="  ",file=manifest)
