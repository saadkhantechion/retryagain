#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
version=$1
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[a-z0-9]+([.-][a-z0-9]+)*)?$ ]] || exit 2
dir="$PWD/.tmp/releases"
work=$(mktemp -d "$dir/.check.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
name=retryagain-$version
(cd "$dir" && shasum -a 256 -c "$name.tar.gz.sha256" && tar -xzf "$name.tar.gz" -C "$work")
validator="$PWD/distribution/verify-package.py"
(cd "$work/$name" && make verify && python3 "$validator" "$version" && make onprem-prerequisite-synth ENV=dev && make onprem-runtime-synth ENV=dev)
bash distribution/check.sh "$work/$name"
