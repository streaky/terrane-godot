#!/usr/bin/env bash
set -euo pipefail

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
artifact=$(terrane build "$here")
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
install -m 755 -- "$artifact" "$work/libround_playtest.so"
cp -- "$here/terrane-playtest.gdextension" "$here/../../../playtest/bootstrap.gd" "$work/"

options=(--fixed-fps 60)
if [[ -n "$movie" ]]; then
    options+=(--write-movie "$movie")
elif [[ -n "$capture" ]]; then
    options+=(--audio-driver Dummy)
else
    options+=(--headless)
fi
timeout 60 "$godot" --path "$project" "${options[@]}" --script "$work/bootstrap.gd" -- \
    "$work/terrane-playtest.gdextension" "$capture" | tee "$work/playtest.log"
# Closing the window or exiting the engine early isn't a played round.
if ! grep -Fxq 'Signal Run playtest passed.' "$work/playtest.log"; then
    printf 'Signal Run exited before the playtest passed.\n' >&2
    exit 1
fi
