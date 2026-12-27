#!/usr/bin/env bash
set -euo pipefail
exec "$(dirname "$0")/../scala-services/build.sh"
