#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

# Each run owns a fresh database, including when two builds run concurrently.
project="retryagain-ftests-$(uuidgen | tr '[:upper:]' '[:lower:]')"
compose=(docker compose -p "$project" -f compose-ftests.yaml)
if [[ ${1:-} == --archive-lambda || ${1:-} == --purge ]]; then
  compose+=(-f floci-poc/compose.yaml)
  export CUCUMBER_FEATURES=classpath:cucumber/features/ArchiveSchedule.feature
  if [[ $1 == --purge ]]; then export CUCUMBER_FEATURES=classpath:cucumber/features/Purge.feature; fi
  export ARCHIVE_LAMBDA_ZIP="$PWD/archive-service/target/archive-lambda.zip"
  sbt --server 'archiveService/lambdaZip'
fi
export FLOCI_PORT=0 POSTGRES_PORT=0 POSTGRES_PASSWORD=demo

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
floci=$("${compose[@]}" port floci 4566)
export FLOCI_ENDPOINT="http://$floci"
# Start a fresh sbt JVM to inherit the port assigned for this run.
sbt --server 'cucumberTests/testOnly cucumber.features.CucumberTestRunner'
