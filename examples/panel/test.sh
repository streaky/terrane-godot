#!/usr/bin/env bash
set -euo pipefail
cd -- "$(dirname -- "$0")"
project=$(./build.sh)
godot --headless --path "$project" --script res://tests/panel.gd

# Godot logs this expected activation error but does not fail the process.
negative_status=0
negative_log=$(godot --headless --path "$project" --script res://tests/missing_registration.gd 2>&1) || negative_status=$?
printf '%s\n' "$negative_log"
if ((negative_status != 0)); then
    exit "$negative_status"
fi
if ! awk '/TerraneBehavior2D/ && /panel[.]unregistered/ { found = 1 } END { exit !found }' <<< "$negative_log"; then
    printf 'Missing-registration diagnostic must name TerraneBehavior2D and panel.unregistered.\n' >&2
    exit 1
fi
