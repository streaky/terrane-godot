#!/usr/bin/env bash
set -euo pipefail

here=$(cd -- "$(dirname -- "$0")" && pwd)
shared=$here/../../../playtest

usage() {
    printf 'Usage: %s PROJECT_DIR [--capture DIR]\n' "$0" >&2
    exit 2
}
fail() { printf '%s\n' "$*" >&2; exit 1; }

(( $# == 1 || $# == 3 )) || usage
project=$(realpath -e -- "$1")
[[ -f "$project/project.godot" ]] || fail "No project.godot in $project"
capture=
if (( $# == 3 )); then
    [[ $2 == --capture && -n $3 ]] || usage
    mkdir -p -- "$3"
    capture=$(realpath -e -- "$3")
fi

godot=${GODOT:-godot}
base=$here/../model/src/base-map.trn
library=$project/bin/libterrain.so
base_digest=$(sha256sum -- "$base" "$library")
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
artifact=$(terrane build "$here")
install -m 755 -- "$artifact" "$work/driver.so"
configure=$(terrane build "$shared/configure")
"$configure" > "$work/driver.gdextension"

# Keep the stage identical for every launch and direct Godot's user:// to
# the same disposable account store, independent of real user profiles.
user_data=$work/data
profiles="$user_data/godot/app_userdata/Terrain Workbench"
alice=$profiles/profile-a.overlay
bob=$profiles/profile-b.overlay
mkdir -p -- "$user_data"

run_phase() {
    local phase=$1 output=${2:-}
    local -a options=(--fixed-fps 60 --headless)
    if [[ -n $output ]]; then
        options=(--fixed-fps 60 --audio-driver Dummy)
    fi
    XDG_DATA_HOME=$user_data timeout 30 "$godot" --path "$project" "${options[@]}" \
        --script "$shared/bootstrap.gd" -- "$work/driver.gdextension" "$phase" "$output" \
        | tee "$work/$phase.log"
    grep -Fxq -- "Terrain phase passed: $phase" "$work/$phase.log" \
        || fail "Game exited before completing terrain phase: $phase"
    [[ $(sha256sum -- "$base" "$library") == "$base_digest" ]] \
        || fail "The authored base or its staged library changed during $phase"
}

# Sparse absolute heights (quarter-metres), row-major, covering both chunks
# with a single persisted entry per sample on the shared border.
cat > "$work/ridge.overlay" <<'OVERLAY'
terrain-overlay-v1 ridge-run 1
16 6 1
15 7 1
16 7 2
17 7 1
14 8 1
15 8 2
16 8 3
17 8 2
18 8 1
15 9 1
16 9 2
17 9 1
16 10 1
OVERLAY
printf 'terrain-overlay-v1 ridge-run 1\n' > "$work/flat.overlay"

expect_overlay() {
    cmp -- "$work/$1.overlay" "$2" || fail "Expected $1 contents at $2"
}

run_phase alice-raise "$capture"
[[ -z $capture || -s $capture/ridge.png ]] || fail 'The rendered phase did not produce ridge.png'
expect_overlay ridge "$alice"
run_phase bob-flat
expect_overlay ridge "$alice"
[[ ! -e $bob ]] || fail 'Viewing the flat track unexpectedly saved a Bob overlay'
run_phase alice-lower
expect_overlay flat "$alice"
run_phase alice-reset
expect_overlay flat "$alice"
run_phase alice-flat
expect_overlay flat "$alice"
[[ ! -e $bob ]] || fail 'Editing as Alice unexpectedly saved a Bob overlay'

# Compare wheel response west and east of the seam and the sprung chassis
# directly over it. Lowered and reset tracks must drive like Bob's flat track.
LC_ALL=C awk '
    $1 == "terrain-drive" && NF == 4 {
        runs++
        for (i = 2; i <= 4; i++) {
            if (runs == 1) flat[i] = $i
            else if (runs == 2 && $i - flat[i] <= 0.12) bad = 1
            else if (runs > 2 && ($i - flat[i] > 0.035 || flat[i] - $i > 0.035)) bad = 1
        }
    }
    END { exit(bad || runs != 4) }
' "$work/bob-flat.log" "$work/alice-lower.log" "$work/alice-reset.log" "$work/alice-flat.log" \
    || fail 'Expected the restored ridge to lift wheel and chassis on both sides and the cleared track to drive flat'

# Rejected legacy data must not be overwritten, but another profile in the
# same account store must still be able to edit and save the original map.
printf 'terrain-overlay-v1 ridge-run 2\n16 8 3\n' > "$work/incompatible.overlay"
cp -- "$work/incompatible.overlay" "$alice"
run_phase incompatible-alice
expect_overlay incompatible "$alice"
expect_overlay ridge "$bob"
printf 'Terrain workbench playtest passed.\n'
