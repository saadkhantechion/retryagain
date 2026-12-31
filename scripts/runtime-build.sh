#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
: "${VERSION:?Missing build version}"
: "${POD_NAME:?Set POD_NAME}"
[[ $POD_NAME =~ ^[a-z][a-z0-9-]{0,14}$ && $POD_NAME != *--* && $POD_NAME != *- ]] ||
  { echo "Invalid POD_NAME" >&2; exit 2; }
[[ $VERSION =~ ^[0-9]{8}_[0-9]{4}_[a-f0-9]{7,40}$ ]] ||
  { echo "Invalid release version" >&2; exit 2; }

region=$(jq -er '.shared.aws.region' cdk/config.json)
account=$(aws sts get-caller-identity --region "$region" --query Account --output text)
[[ $account =~ ^[0-9]{12}$ && $account == "${AWS_ACCOUNT_ID:-$account}" && $account != 111122223333 ]] ||
  { echo "AWS account mismatch or example account" >&2; exit 2; }
export DOCKER_REPOSITORY="$account.dkr.ecr.$region.amazonaws.com"
export DOCKER_DEFAULT_PLATFORM=linux/amd64 BUILDX_NO_DEFAULT_ATTESTATIONS=1
prefix="qtxl-$POD_NAME-fdt"

# Limit config-driven project selection to the known deployable modules.
enabled=$(jq -er '
  .runtime as $r |
  (if $r.console.enabled then ["console"] else [] end) +
  [$r.services | to_entries[] | select(.value.enabled) | .key] +
  ["archive","migrator"] | .[]' cdk/config.json)
modules=()
repositories=()
console=false
for name in $enabled; do
  case "$name" in
    console) console=true ;;
    management|receiver|executor|scheduler|archive|migrator|kafkaReceiver|bulkRetryWorker)
      modules+=("$name") ;;
    *) echo "Unknown service $name" >&2; exit 2 ;;
  esac
  repo="$prefix-$(printf '%s' "$name" | tr '[:upper:]' '[:lower:]')images"
  repositories+=("$repo")
done

# Fail before pushing any image if foundation has not provisioned the entire set.
aws ecr describe-repositories --region "$region" --repository-names "${repositories[@]}" >/dev/null
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/docker" "$work/package/conf"
export RUNTIME_PACKAGE_DIR="$work/package"
ca="$RUNTIME_PACKAGE_DIR/conf/postgres-ca.pem"
if [[ -n ${POSTGRES_CA:-} ]]; then
  cp "$POSTGRES_CA" "$ca"
else
  curl -fsS --proto '=https' "https://truststore.pki.rds.amazonaws.com/$region/$region-bundle.pem" -o "$ca"
fi
if ! grep -q 'BEGIN CERTIFICATE' "$ca" || grep -q 'PRIVATE KEY' "$ca"; then
  echo "Expected a public PostgreSQL CA bundle" >&2
  exit 2
fi

# Keep the selected Docker socket and Buildx plugin while isolating ECR credentials.
socket=${DOCKER_HOST:-$(docker context inspect --format '{{.Endpoints.docker.Host}}')}
plugins="${DOCKER_CONFIG:-$HOME/.docker}/cli-plugins"
if [[ -d $plugins ]]; then ln -s "$plugins" "$work/docker/cli-plugins"; fi
unset DOCKER_CONTEXT
export DOCKER_HOST="$socket" DOCKER_CONFIG="$work/docker"
aws ecr get-login-password --region "$region" |
  docker login --username AWS --password-stdin "$DOCKER_REPOSITORY"

packaged=false
if [[ -f RUNTIME_VERSION ]]; then
  [[ $VERSION == "$(cat RUNTIME_VERSION)" ]] || exit 2
  packaged=true
fi
if $console; then
  image="$DOCKER_REPOSITORY/$prefix-consoleimages:$VERSION"
  source_stage=compiled
  if $packaged; then source_stage=packaged; fi
  docker build --platform linux/amd64 -f retry-console/Dockerfile \
    --build-arg "CONSOLE_SOURCE=$source_stage" -t "$image" .
  docker push "$image"
fi

if $packaged; then
  # Extracted distributions contain native-packager stages, without Scala sources.
  for name in "${modules[@]}"; do
    case "$name" in
      kafkaReceiver) folder=kafka-receiver ;;
      bulkRetryWorker) folder=bulk-retry-worker ;;
      *) folder="$name" ;;
    esac
    stage="$work/$folder"
    cp -R "images/$folder" "$stage"
    layer=$(awk '/^COPY [0-9]+\/opt / {print $2; exit}' "$stage/Dockerfile")
    [[ $layer =~ ^[0-9]+/opt$ ]] || { echo "Invalid image stage" >&2; exit 2; }
    mkdir -p "$stage/$layer/docker/conf"
    cp "$ca" "$stage/$layer/docker/conf/postgres-ca.pem"
    image="$DOCKER_REPOSITORY/$prefix-$(printf '%s' "$name" | tr '[:upper:]' '[:lower:]')images:$VERSION"
    docker build --platform linux/amd64 -t "$image" "$stage"
    docker push "$image"
  done
else
  export ARCHIVE_LAMBDA_IMAGE=true
  targets=()
  for name in "${modules[@]}"; do
    targets+=("${name}Service/Docker/publish")
  done
  (cd scala-services && sbt --server "${targets[@]}")
fi

for repo in "${repositories[@]}"; do
  aws ecr describe-images --region "$region" --repository-name "$repo" \
    --image-ids "imageTag=$VERSION" --query 'imageDetails[0].imageDigest' --output text
done
echo "VERSION=$VERSION"
