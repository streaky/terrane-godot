#!/usr/bin/env bash
# Build into a private sibling before replacing our own disposable project.
set -euo pipefail
cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")"
exec {lock}<"$PWD"
flock "$lock"
mkdir -p .trn
stage=$PWD/.trn/game
if [[ -e $stage || -L $stage ]]; then
    [[ ! -L $stage && -f $stage/.suspension-stage ]] || { echo "Not a suspension stage: $stage" >&2; exit 1; }
fi
work=$(mktemp -d .trn/.publish.XXXXXX)
cleanup() {
    if [[ -d $work/previous && ! -e $stage ]]; then mv -T -- "$work/previous" "$stage" || return 1; fi
    rm -rf -- "$work"
}
trap cleanup EXIT
artifact=$(terrane build .)
configure=$(terrane build configure)
project=$work/game
mkdir -p "$project/.godot" "$project/bin"
"$configure" project > "$project/project.godot"
"$configure" extension > "$project/suspension.gdextension"
"$configure" playground > "$project/playground.tscn"
install -m 755 -- "$artifact" "$project/bin/libsuspension.so"
printf 'res://suspension.gdextension\n' > "$project/.godot/extension_list.cfg"
godot --headless --path "$project" --import > "$work/import.log" 2>&1 || { cat "$work/import.log" >&2; exit 1; }
if grep 'ERROR:' "$work/import.log" >&2; then exit 1; fi
touch "$project/.suspension-stage"
if [[ -d $stage ]]; then mv -T -- "$stage" "$work/previous"; fi
mv -T -- "$project" "$stage"
printf '%s\n' "$stage"
