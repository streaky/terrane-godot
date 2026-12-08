#!/usr/bin/env bash
set -euo pipefail
cd -- "$(dirname -- "$0")"
app=$(terrane build .)
mkdir -p .trn/game/.godot
install -m 644 game/project.godot game/*.tscn .trn/game/
# No global script classes: this game runs entirely from its Terrane host.
printf 'list=[]\n' > .trn/game/.godot/global_script_class_cache.cfg
printf '%s\n' "$app"
