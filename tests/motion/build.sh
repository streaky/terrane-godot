#!/usr/bin/env bash
# Build the Terrane extension and stage a runnable, disposable Godot project.
set -euo pipefail
cd -- "$(dirname -- "$0")"
artifact=$(terrane build .)
stage=${MOTION_STAGE:-$PWD/.trn/game}
./stage-project.sh "$stage" "$artifact" "$@"
cp -R game/tests "$stage/"
realpath "$stage"
