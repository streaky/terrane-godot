#!/usr/bin/env bash
# The executable registers the extension itself. Do not copy the other entry
# point's extension descriptor or editor cache into this project.
set -euo pipefail
cd -- "$(dirname -- "$0")"
stage=${MOTION_HOST_STAGE:-$PWD/.trn/game}
app=$(terrane build .)
../stage-project.sh "$stage" '' "$@"
# Export templates read the script-class inventory rather than scanning for
# scripts. The three assets staged above declare no global script classes.
printf 'list=[]\n' > "$stage/.godot/global_script_class_cache.cfg"
printf '%s\n' "$app"
