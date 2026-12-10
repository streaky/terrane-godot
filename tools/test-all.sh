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
run bash tests/scene-views/test.sh
run terrane test examples/round/rules
run terrane test examples/suspension/model
run terrane test examples/observatory/model
run bash tests/rendering/test.sh
run bash tests/rigid-physics/test.sh
run python3 tests/game-authoring/suspension-staging.py
run python3 tests/motion/tests/generation.py
run python3 tests/shared-theme/test.py
# Use fresh stages: never replace a developer's existing hand-authored scene.
for mode in generated authored; do
    args=()
    if [[ $mode == authored ]]; then args+=(--authored --authored-project --authored-extension); fi
    motion=$(MOTION_STAGE="$work/$mode" run tests/motion/build.sh "${args[@]}")
    expect 'Second kept moving' godot --headless --path "$motion" --fixed-fps 30 --script res://tests/motion.gd
done
export MOTION_HOST_STAGE="$work/embedded"
host=$(run tests/motion/host/build.sh --authored)
run python3 tests/motion/host/test.py "$host" "$engine"
room=$(run tests/room/build.sh)
run python3 tests/room/test.py "$room" "$engine"
signals=$(run terrane build tests/room/tests/signals)
expect 'signal lifecycle passed' "$signals" "$engine" tests/room/.trn/game
run tests/panel/test.sh
run tests/panel/tests/editor-roundtrip.sh
round=$(run examples/round/build.sh)
run python3 tests/game-authoring/test.py round "$round"
run examples/round/playtest/test.sh "$round"
expect 'generated relay motion, pause and resume, and shared dispatch theme passed.' godot --headless --fixed-fps 60 --path "$round" --script res://tests/authoring.gd
export SIGNAL_RUN_HOST_STAGE="$work/signal-host"
app=$(run examples/round/host/build.sh)
run examples/round/host/test.sh "$app" "$engine" "$SIGNAL_RUN_HOST_STAGE"
expect 'Signal Run input passed.' godot --headless --fixed-fps 60 --path "$round" --script res://tests/input.gd
expect 'private flash and reset' godot --headless --fixed-fps 60 --path "$round" --script res://tests/feedback.gd
expect 'Mixed audio:' godot --headless --audio-driver Dummy --path "$round" --script res://tests/audio.gd
expect 'typed material operations passed' bash tests/materials/test.sh
run python3 tests/game-authoring/station-staging.py
station=$(run examples/station/build.sh)
run python3 tests/game-authoring/test.py station "$station"
run examples/station/playtest/test.sh "$station"
expect 'both handoffs' godot --headless --fixed-fps 60 --path "$station" --script res://tests/model.gd
expect 'without false arrival' godot --headless --fixed-fps 60 --path "$station" --script res://tests/navigation.gd
rig=$(run examples/suspension/build.sh)
run examples/suspension/playtest/test.sh "$rig"
observatory=$(run examples/observatory/build.sh)
run examples/observatory/playtest/test.sh "$observatory"
run bash tests/animation-tree/test.sh
courier=$(run examples/courier/build.sh)
run examples/courier/playtest/test.sh "$courier"
run bash tests/keyboard-input/test.sh
run bash tests/spatial-menu/test.sh
run terrane test examples/target-room/net
run terrane test examples/target-room/model
room=$(run examples/target-room/build.sh)
run examples/target-room/playtest/test.sh "$room"
run bash tests/grid-chunk/test.sh
run terrane test examples/terrain/model
terrain=$(run examples/terrain/build.sh)
run examples/terrain/playtest/test.sh "$terrain"
printf '\nHeadless checks passed. Skipped (display required): pointer capture and the Light Relay two-client scored duel with screenshots, playthrough captures and movies, shader pixel comparisons, station camera pixels, and the visible editor capture.\n'
