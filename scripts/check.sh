set -eu
docker compose up -d --build api
for i in $(seq 1 90); do
  if curl -fsS http://localhost:8080/health >/dev/null 2>&1; then
    exec docker compose run --rm acceptance
  fi
  sleep 2
done
docker compose logs api
exit 1