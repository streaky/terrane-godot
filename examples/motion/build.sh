#!/usr/bin/env bash
# Build the Terrane extension and stage a runnable, disposable Godot project.
set -euo pipefail
cd -- "$(dirname -- "$0")"
artifact=$(terrane build .)
stage=.trn/game
mkdir -p "$stage/bin" "$stage/.godot"
cp -R game/. "$stage/"
install -m 755 "$artifact" "$stage/bin/libmotion.so"
# Load the class at engine startup, not partway through an editor import.
# The scene uses only built-in polygons; there are no assets to import.
printf 'res://motion.gdextension\n' > "$stage/.godot/extension_list.cfg"
printf '%s\n' "$PWD/$stage"
