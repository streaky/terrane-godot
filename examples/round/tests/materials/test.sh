#!/usr/bin/env bash
set -euo pipefail
cd -- "$(dirname -- "$0")"
artifact=$(terrane build .)
stage=$(mktemp -d)
trap 'rm -rf -- "$stage"' EXIT
cp -R game/. "$stage/"
mkdir -p "$stage/.godot" "$stage/bin"
install -m 755 "$artifact" "$stage/bin/libmaterials_test.so"
printf 'res://materials.gdextension\n' > "$stage/.godot/extension_list.cfg"
XDG_DATA_HOME="$stage/data" "${GODOT:-godot}" --headless --path "$stage" --script res://test.gd
