#!/usr/bin/env bash
# Import the glTF with stock Godot in the staged project, never in game/.
set -euo pipefail
cd -- "$(dirname -- "$0")"
artifact=$(terrane build .)
configure=$(terrane build configure)
stage=${STATION_STAGE:-.trn/game}
mkdir -p "$stage/.godot" "$stage/bin"
cp -R game/models game/tests "$stage/"
"$configure" project > "$stage/project.godot"
"$configure" extension > "$stage/station.gdextension"
for scene in station navigation monitor; do
    "$configure" "$scene" > "$stage/$scene.tscn"
done
install -m 755 "$artifact" "$stage/bin/libstation.so"
printf 'res://station.gdextension\n' > "$stage/.godot/extension_list.cfg"
godot --headless --path "$stage" --import >&2
realpath -- "$stage"
