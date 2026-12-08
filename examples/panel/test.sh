#!/usr/bin/env bash
set -euo pipefail
cd -- "$(dirname -- "$0")"
project=$(./build.sh)
log=$(mktemp)
trap 'rm -f -- "$log"' EXIT
run() {
    timeout 45 godot --headless --path "$project" --script "res://tests/$1.gd" 2>&1 | tee "$log"
    grep -Fxq "$2" "$log"
}
run panel 'Panel: both authored button paths produced independent results.'

# Godot logs this expected activation error but does not fail the process.
run missing_registration 'Panel: unregistered behavior produced no result.'
if ! awk '/TerraneBehavior2D/ && /panel[.]unregistered/ { found = 1 } END { exit !found }' "$log"; then
    printf 'Missing-registration diagnostic must name TerraneBehavior2D and panel.unregistered.\n' >&2
    exit 1
fi
