#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

# Each run owns a fresh database, including when two builds run concurrently.
project="retryagain-ftests-$(uuidgen | tr '[:upper:]' '[:lower:]')"
compose=(docker compose -p "$project" -f compose-ftests.yaml)
export POSTGRES_PORT=0 POSTGRES_PASSWORD=demo

cleanup() {
  local result=$?
  trap - EXIT
  "${compose[@]}" down --volumes || result=1
  exit "$result"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

"${compose[@]}" up -d --wait --wait-timeout 60
db=$("${compose[@]}" port db 5432)
export POSTGRES_URL="jdbc:postgresql://$db/retryagain_ftests"
# Start a fresh sbt JVM to inherit the port assigned for this run.
sbt --server 'acceptanceTests/testOnly cucumber.features.CucumberTestRunner'
