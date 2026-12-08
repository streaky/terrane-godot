#!/usr/bin/env bash
set -euo pipefail
cd -- "$(dirname -- "$0")"
app=$(terrane build .)
stage=${SIGNAL_RUN_HOST_STAGE:-}
if [[ -n "$stage" ]]; then
    ../stage-project.sh "$stage"
else
    # Replace only the host's disposable development stage.
    stage=$(mktemp -d .trn/game.XXXXXX)
    trap 'rm -rf -- "$stage"' EXIT
    ../stage-project.sh "$stage"
fi
# The embedded export template reads the class inventory without scanning.
mkdir -p -- "$stage/.godot"
printf 'list=[]\n' > "$stage/.godot/global_script_class_cache.cfg"
if [[ -z ${SIGNAL_RUN_HOST_STAGE:-} ]]; then
    rm -rf -- .trn/game
    mv -T -- "$stage" .trn/game
    trap - EXIT
fi
printf '%s\n' "$app"
