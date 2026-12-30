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
export VERSION="$(date -u +%Y%m%d_%H%M)_$(git rev-parse --short HEAD)"
export ARCHIVE_LAMBDA_IMAGE=true
(cd scala-services && sbt --server 'show migratorService/Docker/stage' 'show managementService/Docker/stage' \
 'show receiverService/Docker/stage' 'show archiveService/Docker/stage' 'show schedulerService/Docker/stage' 'show executorService/Docker/stage' 'show bulkRetryWorkerService/Docker/stage' 'show kafkaReceiverService/Docker/stage') | tee "$work/stage.log"
python3 distribution/package.py "$version" "$work/stage.log" "$work/$name"
COPYFILE_DISABLE=1 tar -czf "$work/$name.tar.gz" -C "$work" "$name"
(cd "$work" && shasum -a 256 "$name.tar.gz" > "$name.tar.gz.sha256")
ln "$work/$name.tar.gz" "$file"
ln "$work/$name.tar.gz.sha256" "$file.sha256"
echo "Internal release candidate: $file"
