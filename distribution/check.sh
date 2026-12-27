#!/usr/bin/env bash
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
source "$root/scripts/demo-auth.sh"
export CONSOLE_PORT=0
unset COMPOSE_PROJECT_NAME RETRYAGAIN_PROJECT RETRYAGAIN_DATABASE DB_PASSWORD APP_PASSWORD MIGRATION_PASSWORD
cd "$1"
[[ ! -e .env ]] || { echo "Use a fresh extraction for this test" >&2; exit 1; }
./retryagain init
project=$(sed -n 's/^RETRYAGAIN_PROJECT=//p' .env)
[[ "$project" =~ ^retryagain-[a-f0-9]{10}$ ]] || exit 1
dc() { docker compose -p "$project" -f compose.yaml "$@"; }
sql() { dc exec -T db psql -X -v ON_ERROR_STOP=1 -U postgres -d "$1" -Atc "$2"; }
cleanup() {
  result=$?
  if ((result)); then dc logs --tail 6 api management executor scheduler || true; fi
  dc --profile migration down -v || result=1
  exit "$result"
}
trap cleanup EXIT
./retryagain build
./retryagain db
./retryagain migrate
first=tenant_00000000000000000000000000000001
second=tenant_00000000000000000000000000000002
sql postgres "INSERT INTO platform.tenants(tenant_id,tenant_name,subdomain) VALUES ('00000000-0000-0000-0000-000000000002','Second','second')"
./retryagain migrate
for schema in "$first" "$second"; do
  [[ $(sql postgres "SELECT count(*) FROM $schema.flyway_schema_history WHERE success AND version::integer=1") == 1 ]] || exit 1
  sql postgres "INSERT INTO $schema.callbacks(name,endpoint) VALUES ('$schema','{\"http\":{\"url\":\"https://example.com\"}}')"
done
./retryagain up
port=$(dc port console 8080)
curl -fsS "http://$port/" | grep -q RetryAgain
curl -fsS -H "Authorization: Bearer $DEMO_OPERATOR" -H 'Content-Type: application/json; version=1.0' "http://$port/management/callbacks" | grep -q "$first"
if ./retryagain backup busy.dump; then exit 1; fi
./retryagain stop
./retryagain backup baseline.dump
cp baseline.dump invalid.dump
cp baseline.dump.sha256 invalid.dump.sha256
echo bad >> invalid.dump
if ./retryagain restore invalid.dump badrestore; then exit 1; fi
[[ $(sql postgres "SELECT count(*) FROM pg_database WHERE datname='badrestore'") == 0 ]] || exit 1
# The production classpath contains only the pre-release V001 baseline.
# Make two throwaway future versions visible to this test process alone.
for kind in migration platform; do
  mkdir -p "fixture/db/$kind"
  echo 'CREATE TABLE upgrade_probe(version integer PRIMARY KEY); INSERT INTO upgrade_probe VALUES (2);' > "fixture/db/$kind/V002__intermediate.sql"
  echo 'INSERT INTO upgrade_probe SELECT version + 1 FROM upgrade_probe;' > "fixture/db/$kind/V003__target.sql"
done
upgrade() {
  dc run --no-deps --rm -v "$PWD/fixture:/fixture:ro" --entrypoint java migrator \
    -cp '/fixture:/opt/docker/lib/*' retryagain.migrator.MigratorMain
}
upgrade
upgrade
for schema in platform "$first" "$second"; do
  [[ $(sql postgres "SELECT array_agg(version ORDER BY version) FROM $schema.upgrade_probe") == '{2,3}' ]] || exit 1
done
./retryagain restore baseline.dump recovered
if ./retryagain restore baseline.dump recovered; then exit 1; fi
for schema in "$first" "$second"; do
  for database in postgres recovered; do
    [[ $(sql "$database" "SELECT name FROM $schema.callbacks") == "$schema" ]] || exit 1
  done
  [[ $(sql recovered "SELECT to_regclass('$schema.upgrade_probe') IS NULL") == t ]] || exit 1
done
umask 077
sed 's/^RETRYAGAIN_DATABASE=.*/RETRYAGAIN_DATABASE=recovered/' .env > new.env
mv new.env .env
./retryagain migrate
./retryagain up
port=$(dc port console 8080)
curl -fsS -H "Authorization: Bearer $DEMO_OPERATOR" -H 'Content-Type: application/json; version=1.0' "http://$port/management/callbacks" | grep -q "$first"
echo "Verified fresh install, two tenant schemas, skipped upgrade, repeat migration and restore"
