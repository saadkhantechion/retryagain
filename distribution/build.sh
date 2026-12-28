#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
version=$1
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[a-z0-9]+([.-][a-z0-9]+)*)?$ ]] || { echo "Provide VERSION=x.y.z[-prerelease]" >&2; exit 2; }
mkdir -p .tmp/releases
output="$PWD/.tmp/releases"
name=retryagain-$version
file=$output/$name.tar.gz
[[ ! -e $file && ! -e $file.sha256 ]] || { echo "Version already packaged. Choose a new VERSION." >&2; exit 1; }
work=$(mktemp -d "$output/.stage.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
make retry-console-build
(cd scala-services && sbt --server 'show migrator/Docker/stage' 'show management/Docker/stage' \
 'show receiver/Docker/stage' 'show scheduler/Docker/stage' 'show executor/Docker/stage' 'show bulkRetryWorker/Docker/stage' 'show kafkaReceiver/Docker/stage') | tee "$work/stage.log"
python3 distribution/package.py "$version" "$work/stage.log" "$work/$name"
COPYFILE_DISABLE=1 tar -czf "$work/$name.tar.gz" -C "$work" "$name"
(cd "$work" && shasum -a 256 "$name.tar.gz" > "$name.tar.gz.sha256")
ln "$work/$name.tar.gz" "$file"
ln "$work/$name.tar.gz.sha256" "$file.sha256"
echo "Internal release candidate: $file"
