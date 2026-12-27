#!/usr/bin/env bash
set -euo pipefail
profile=${CONFIG:-}
if [[ -n ${POSTGRES_CA:-} && $POSTGRES_CA != /* ]]; then export POSTGRES_CA="$PWD/$POSTGRES_CA"; fi
if [[ -n "$profile" && "$profile" != /* ]]; then profile="$PWD/$profile"; fi
cd "$(dirname "$0")"
if [[ "$1" == test ]]; then
  exec docker run --rm -v "$PWD:/app" -w /app node:22-alpine sh -ec 'npm ci --ignore-scripts --no-audit --no-fund && npm test'
fi
[[ $1 =~ ^(saas-platform|saas-tenant|onprem)-(prerequisite|runtime)-(synth|deploy|publish|migrate)$ ]] || exit 2
owner=${BASH_REMATCH[1]}
layer=${BASH_REMATCH[2]}
action=${BASH_REMATCH[3]}
component=${owner#saas-}
stage=${ENV:-dev}
[[ "$stage" == dev || "$stage" == prod ]] || { echo 'ENV must be dev or prod' >&2; exit 2; }
profile=${profile:-"$PWD/${owner/-//}/$layer/config/$stage.json"}
[[ -f "$profile" ]] || { echo "Missing configuration: $profile" >&2; exit 2; }
assembly="cdk.out-$owner-$layer"
mount=()
if [[ "$layer" == runtime ]]; then
  ui=tenant-console
  if [[ $component == platform ]]; then ui=platform-console; fi
  if node -e 'if (!JSON.parse(require("fs").readFileSync(process.argv[1])).console.enabled) process.exit(1)' "$profile"; then
    if [[ ! -f ../VERSION ]]; then make -C .. "$ui-build"; fi
    [[ -f "../$ui/dist/index.html" ]] || { echo "Missing console assets" >&2; exit 1; }
    mount=(-v "$PWD/../$ui/dist:/console:ro" -e RA_ASSETS=/console)
  fi
fi
docker run --rm ${mount[@]+"${mount[@]}"} -v "$PWD:/app" -v "$profile:/input.json:ro" -w /app \
  -e RA_TARGET="$owner-$layer" -e RA_CONFIG=/input.json -e AWS_EC2_METADATA_DISABLED=true node:22-alpine \
  sh -ec 'npm ci --ignore-scripts --no-audit --no-fund && npm run synth -- --no-lookups --output "$1"' sh "$assembly"
if [[ "$action" != synth ]]; then
  node dist/common/deploy.js "$component" "$layer" "$profile" "$assembly" "$action"
fi
