#!/usr/bin/env bash
# The executable registers the extension itself. Do not copy the other entry
# point's extension descriptor or editor cache into this project.
set -euo pipefail
cd -- "$(dirname -- "$0")"
app=$(terrane build .)
mkdir -p .trn/game/.godot
install -m 644 ../game/{project.godot,arrival.tscn} .trn/game/
../stage-scene.sh .trn/game "$@"
# Export templates read the script-class inventory rather than scanning for
# scripts. The three assets staged above declare no global script classes.
printf 'list=[]\n' > .trn/game/.godot/global_script_class_cache.cfg
printf '%s\n' "$app"
