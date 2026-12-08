#!/usr/bin/env bash
set -euo pipefail
# Arguments supplied by the example launcher; everything else is shared.
driver=$1
marker=$2
shift 2

usage() {
    printf 'Usage: %s PROJECT_DIR [--capture DIR] [--movie PATH.avi]\n' "$0" >&2
    exit 2
}

(( $# > 0 )) || usage
project=$(realpath -e -- "$1")
shift
[[ -f "$project/project.godot" ]] || { printf 'No project.godot in %s\n' "$project" >&2; exit 2; }
capture=
movie=
while (( $# )); do
    (( $# >= 2 )) && [[ -n "$2" ]] || usage
    case "$1" in
        --capture)
            mkdir -p -- "$2"
            capture=$(realpath -e -- "$2")
            ;;
        --movie)
            [[ "$2" == *.avi ]] || usage
            mkdir -p -- "$(dirname -- "$2")"
            movie=$(realpath -m -- "$2")
            ;;
        *) usage ;;
    esac
    shift 2
done

godot=${GODOT:-}
if [[ -z "$godot" ]]; then
    bundled="$(dirname -- "$project")/runtime/godot"
    if [[ -x "$bundled" ]]; then
        godot=$bundled
    else
        godot=godot
    fi
fi
if [[ "$godot" == */* ]]; then
    godot=$(realpath -e -- "$godot")
fi
here=$(cd -- "$(dirname -- "$0")" && pwd)
artifact=$(terrane build "$driver")
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
install -m 755 -- "$artifact" "$work/driver.so"
configure=$(terrane build "$here/configure")
"$configure" > "$work/driver.gdextension"

options=(--fixed-fps 60)
if [[ -n "$movie" ]]; then
    options+=(--write-movie "$movie")
elif [[ -n "$capture" ]]; then
    options+=(--audio-driver Dummy)
else
    options+=(--headless)
fi
timeout 60 "$godot" --path "$project" "${options[@]}" --script "$here/bootstrap.gd" -- \
    "$work/driver.gdextension" "$capture" | tee "$work/playtest.log"
# Closing a window early is not a completed playthrough.
if ! grep -Fxq "$marker" "$work/playtest.log"; then
    printf 'Game exited before the playtest passed: %s\n' "$marker" >&2
    exit 1
fi
