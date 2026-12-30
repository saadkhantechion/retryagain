set -eu
cd "$(dirname "$0")/.."
(
  cd scala-services
  VERSION=local sbt ';Test/compile;receiverService/Test/runMain retryagain.receiver.RegistryCheckMain;migratorService/Docker/publishLocal;receiverService/Docker/publishLocal'
)
cd scala-services
if [ -z "${RETRYAGAIN_AUTH_PUBLIC_KEY:-}" ]; then
  . ../scripts/demo-auth.sh
fi
docker compose up -d api
for i in $(seq 1 90); do
  if curl --max-time 3 -fsS http://localhost:8080/health >/dev/null 2>&1; then
    exit 0
  fi
  if [ -z "$(docker compose ps -q --status running api)" ]; then break; fi
  sleep 2
done
docker compose logs migrator api
exit 1
