#!/usr/bin/env bash
set -euo pipefail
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
case "$1" in
  foundation-synth|runtime-synth) layer=${1%-synth}; action=synth ;;
  cdk-foundation-create|cdk-runtime-create|cdk-foundation-destroy|cdk-runtime-destroy)
    target=${1#cdk-}
    layer=${target%-*}
    action=${target##*-}
    ;;
  *) echo "Unknown CDK command: $1" >&2; exit 2 ;;
esac
if [[ $layer == runtime && $action != destroy ]]; then
  : "${VERSION:?Supply VERSION from make runtime-build}"
fi
if [[ $action != synth ]]; then
  caller=$(aws sts get-caller-identity --query Account --output text --region "$(node -p 'require("./config.json").shared.aws.region')")
  [[ ${AWS_ACCOUNT_ID:-$caller} == "$caller" ]] || { echo 'AWS account mismatch' >&2; exit 2; }
  export AWS_ACCOUNT_ID=$caller
fi
[[ $POD_NAME =~ ^[a-z][a-z0-9-]{0,14}$ ]] || exit 2
if [[ $action == destroy ]]; then
  npm run build
  exec node generated/dist/common/destroy.js "$layer"
fi
assembly="generated/cdk.out-$POD_NAME-$layer"
RA_TARGET=$layer AWS_EC2_METADATA_DISABLED=true npm run synth -- --no-lookups --output "$assembly"
if [[ $action == create ]]; then
  node generated/dist/common/deploy.js "$layer" "$assembly"
fi
