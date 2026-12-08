#!/usr/bin/env bash
# Import the glTF with stock Godot in the staged project, never in game/.
set -euo pipefail
cd -- "$(dirname -- "$0")"
artifact=$(terrane build .)
stage=.trn/game
mkdir -p "$stage/.godot" "$stage/bin"
cp -R game/. "$stage/"
install -m 755 "$artifact" "$stage/bin/libstation.so"
printf 'res://station.gdextension\n' > "$stage/.godot/extension_list.cfg"
godot --headless --path "$stage" --import >&2
printf '%s\n' "$PWD/$stage"
