#!/usr/bin/env bash
set -euo pipefail
if [[ -n ${POSTGRES_CA:-} && $POSTGRES_CA != /* ]]; then export POSTGRES_CA="$PWD/$POSTGRES_CA"; fi
cd "$(dirname "$0")"
  if [[ ! -x node_modules/.bin/tsc ]] || ! cmp -s package-lock.json generated/installed.lock; then
  npm ci --ignore-scripts --no-audit --no-fund
  mkdir -p generated
  cp package-lock.json generated/installed.lock
fi
if [[ $1 == test ]]; then exec npm test; fi
: "${POD_NAME:?Set POD_NAME}"
if [[ $1 == preflight ]]; then
  npm run build
  VERSION=20000101_0000_0000000 exec node generated/dist/preflight.js
fi
[[ $1 =~ ^(foundation|runtime)-(synth|deploy|build)$ ]] || exit 2
layer=${BASH_REMATCH[1]}
action=${BASH_REMATCH[2]}
if [[ $layer == runtime ]]; then
  : "${VERSION:?Supply VERSION from make runtime-build}"
fi
if [[ $action != synth ]]; then
  caller=$(aws sts get-caller-identity --query Account --output text --region "$(node -p 'require("./config.json").shared.aws.region')")
  [[ ${AWS_ACCOUNT_ID:-$caller} == "$caller" ]] || { echo 'AWS account mismatch' >&2; exit 2; }
  export AWS_ACCOUNT_ID=$caller
fi
[[ $POD_NAME =~ ^[a-z][a-z0-9-]{0,14}$ ]] || exit 2
if [[ $action == build ]]; then
  npm run build
  exec node generated/dist/runtime/src/release.js
fi
assembly="generated/cdk.out-$POD_NAME-$layer"
if [[ $layer == runtime && $(node -p 'require("./config.json").runtime.console.enabled') == true ]]; then
  if [[ ! -f ../VERSION ]] && { [[ ! -f ../retry-console/dist/index.html ]] ||
    [[ -n $(find ../retry-console/src ../retry-console/index.html ../retry-console/package*.json ../console-login.ts -newer ../retry-console/dist/index.html -print -quit) ]]; }; then
    make -C .. retry-console-build
  fi
  export RA_ASSETS=../retry-console/dist
fi
RA_TARGET=$layer AWS_EC2_METADATA_DISABLED=true npm run synth -- --no-lookups --output "$assembly"
if [[ $action != synth ]]; then
  node generated/dist/common/deploy.js "$layer" "$assembly" "$action"
fi
