#!/usr/bin/env bash
set -euo pipefail
if (( $# != 3 )); then
    printf 'Usage: %s HOST_EXECUTABLE ENGINE_LIBRARY EMBEDDED_PROJECT\n' "$0" >&2
    exit 2
fi
here=$(cd -- "$(dirname -- "$0")" && pwd)
project=$(realpath -e -- "$3")
if [[ -e "$project/.godot/extension_list.cfg" || -n $(find "$project" \( -name '*.gdextension' -o -name '*.so' \) -print -quit) ]]; then
    printf 'The embedded stage must not contain the stock extension.\n' >&2
    exit 1
fi

# Install the test driver on a copy, never in the launchable game.
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
cp -R -- "$project" "$work/game"
cp -- "$here/probe.gd" "$work/game/"
printf '\n[autoload]\nEmbeddedProbe="*res://probe.gd"\n' >> "$work/game/project.godot"
timeout 12 "$1" "$2" "$work/game" --headless 2>&1 | tee "$work/host.log"
for marker in 'Signal Run active: res://title.tscn' 'Signal Run active: res://room.tscn' \
    'Signal Run embedded input passed.' 'Signal Run returned to Terrane.'; do
    grep -Fxq -- "$marker" "$work/host.log"
done
! grep -Eq 'ERROR:|^Signal Run:|^Signal Run (music|pickup audio):' "$work/host.log"
