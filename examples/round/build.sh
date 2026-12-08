#!/usr/bin/env bash
set -euo pipefail
cd -- "$(dirname -- "$0")"
artifact=$(terrane build .)
# Build a fresh project before replacing the disposable development stage.
stage=$(mktemp -d .trn/game.XXXXXX)
trap 'rm -rf -- "$stage"' EXIT
./stage-project.sh "$stage" "$artifact"
cp -R -- game/tests "$stage/"
rm -rf -- .trn/game
mv -T -- "$stage" .trn/game
trap - EXIT
printf '%s\n' "$PWD/.trn/game"
