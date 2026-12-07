#!/usr/bin/env bash
set -euo pipefail
cd -- "$(dirname -- "$0")"
artifact=$(terrane build .)
stage=.trn/game
mkdir -p "$stage/.godot" "$stage/bin"
cp -R game/. "$stage/"
install -m 755 "$artifact" "$stage/bin/libround.so"
printf 'res://round.gdextension\n' > "$stage/.godot/extension_list.cfg"
printf '%s\n' "$PWD/$stage"
