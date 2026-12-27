"""Inventory the deployed application libraries and preserve upstream notices."""
import hashlib
import json
import os
import re
import sys
import xml.etree.ElementTree as ET
from pathlib import Path
from zipfile import ZipFile

root = Path(__file__).resolve().parents[1]
out = Path(sys.argv[1])
notices = out / "notices"
notices.mkdir(exist_ok=True)
components = []
unknown = []
poms = {}
for base in (Path(os.getenv("COURSIER_CACHE",Path.home()/".cache/coursier/v1")),
             Path.home()/"Library/Caches/Coursier/v1",Path.home()/".m2/repository"):
    if base.exists():
        for pom in base.rglob("*.pom"):
            poms.setdefault(pom.name, []).append(pom)


def license_names(pom, depth=0):
    if depth > 6:
        return []
    doc = ET.parse(pom)
    licenses = [item.text.strip() for item in doc.findall("./{*}licenses/{*}license/{*}name") if item.text]
    if licenses:
        return licenses
    parent = doc.find("./{*}parent")
    if parent is not None:
        group, name, version = [parent.findtext("{*}"+key,"") for key in ("groupId","artifactId","version")]
        for candidate in poms.get(name+"-"+version+".pom",[]):
            if "/"+group.replace(".","/")+"/" in str(candidate):
                return license_names(candidate,depth+1)
    return []


def add(name, version, licenses, group=None, digest=None):
    component = dict(type="library",name=name,version=version)
    if group:
        component["group"] = group
    if digest:
        component["hashes"] = [{"alg":"SHA-256","content":digest}]
    if licenses:
        component["licenses"] = [{"license":{"name":value}} for value in licenses]
    else:
        unknown.append(name)
    components.append(component)


seen = set()
for jar in sorted((out/"images").rglob("*.jar")):
    digest = hashlib.sha256(jar.read_bytes()).hexdigest()
    if digest in seen:
        continue
    seen.add(digest)
    if "/4/opt/docker/lib/" in str(jar):
        add(jar.name.split(".")[0],(out/"VERSION").read_text().strip(),["RetryAgain terms pending"],"retryagain",digest)
        continue
    group, name, version, licenses = None,jar.stem,"unknown",[]
    for match in re.finditer(r"\.",jar.stem):
        group_id = jar.stem[:match.start()]
        for pom in poms.get(jar.stem[match.end():]+".pom",[]):
            if "/"+group_id.replace(".","/")+"/" in str(pom):
                group,name,version=group_id,pom.parent.parent.name,pom.parent.name
                licenses=license_names(pom)
                break
        if group:
            break
    add(name, version, licenses,group,digest)
    with ZipFile(jar) as z:
        for index, entry in enumerate(z.namelist()):
            if re.search(r"(^|/)(license|notice|copying)([.-].*)?$",entry,re.I) and not entry.endswith("/"):
                (notices/(jar.stem+"-"+str(index)+".txt")).write_bytes(z.read(entry))

ui = root/"tenant-console"
for path, info in sorted(json.loads((ui/"package-lock.json").read_text())["packages"].items()):
    if not path or info.get("dev"):
        continue
    package = ui/path
    name = path.split("node_modules/")[-1]
    license_id = info.get("license") or json.loads((package/"package.json").read_text()).get("license")
    add(name,info["version"],[license_id] if license_id else [],"npm")
    for entry in package.iterdir():
        if entry.is_file() and entry.name.lower().startswith(("license","notice","copying")):
            (notices/(name.replace("/","-")+"-"+entry.name+".txt")).write_bytes(entry.read_bytes())

bom={"bomFormat":"CycloneDX","specVersion":"1.5","version":1,"components":components}
(out/"sbom.cdx.json").write_text(json.dumps(bom,indent=2)+"\n")
(out/"license-review.txt").write_text("Review all licenses and notices before distribution. Unresolved metadata:\n"+"\n".join(unknown)+"\n")
print(len(components),"components;",len(unknown),"missing license metadata")
