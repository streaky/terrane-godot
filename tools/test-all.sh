#!/usr/bin/env bash
# Exercise library contracts through their independent Terrane consumers.
set -euo pipefail
cd -- "$(dirname -- "$0")/.."
engine=${GODOT_LIBRARY:-.trn/engine/libgodot.so}
[[ -f $engine ]] || { printf 'Missing %s; run tools/build-libgodot.sh or set GODOT_LIBRARY.\n' "$engine" >&2; exit 1; }
engine=$(realpath "$engine")
unset DISPLAY WAYLAND_DISPLAY PANEL_EDITOR_CAPTURE
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
log=$work/check.log
run() { printf '\nChecking: %s\n' "$*" >&2; timeout -k 5 300 "$@"; }
expect() {
    local marker=$1; shift
    run "$@" 2>&1 | tee "$log"
    grep -Fq -- "$marker" "$log" || { printf 'Missing completion message: %s\n' "$marker" >&2; return 1; }
}
run terrane test authoring
run terrane test examples/round/rules
run python3 examples/motion/tests/generation.py
run python3 examples/shared-theme/test.py
# Use fresh stages: never replace a developer's existing hand-authored scene.
for mode in generated authored; do
    args=()
    if [[ $mode == authored ]]; then args+=(--authored --authored-project --authored-extension); fi
    motion=$(MOTION_STAGE="$work/$mode" run examples/motion/build.sh "${args[@]}")
    expect 'Second kept moving' godot --headless --path "$motion" --fixed-fps 30 --script res://tests/motion.gd
done
export MOTION_HOST_STAGE="$work/embedded"
host=$(run examples/motion/host/build.sh --authored)
run python3 examples/motion/host/test.py "$host" "$engine"
room=$(run examples/room/build.sh)
run python3 examples/room/test.py "$room" "$engine"
signals=$(run terrane build examples/room/tests/signals)
expect 'signal lifecycle passed' "$signals" "$engine" examples/room/.trn/game
run examples/panel/test.sh
run examples/panel/tests/editor-roundtrip.sh
round=$(run examples/round/build.sh)
run examples/round/playtest/test.sh "$round"
expect 'Signal Run input passed.' godot --headless --fixed-fps 60 --path "$round" --script res://tests/input.gd
expect 'private flash and reset' godot --headless --fixed-fps 60 --path "$round" --script res://tests/feedback.gd
expect 'Mixed audio:' godot --headless --audio-driver Dummy --path "$round" --script res://tests/audio.gd
expect 'typed material operations passed' bash examples/round/tests/materials/test.sh
station=$(run examples/station/build.sh)
expect 'both handoffs' godot --headless --fixed-fps 60 --path "$station" --script res://tests/model.gd
expect 'without false arrival' godot --headless --fixed-fps 60 --path "$station" --script res://tests/navigation.gd
printf '\nHeadless checks passed. Skipped (display required): playthrough captures and movies, shader pixel comparisons, station camera pixels, and the visible editor capture.\n'
