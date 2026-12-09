#!/usr/bin/env bash
set -euo pipefail
cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")"
exec bash ../../tools/stage-single-scene.sh observatory observatory
