#!/usr/bin/env bash
# From the example's package root: stage-single-scene.sh NAME SCENE [RELATIVE_ASSET ...]
set -euo pipefail
name=$1
scene=$2
exec {lock}<"$PWD"
flock "$lock"
fail() { printf '%s\n' "$*" >&2; exit 1; }
shift 2
for asset in "$@"; do
    [[ -n $asset && $asset != /* && /$asset/ != */../* ]] || fail "Expected a relative asset path without '..': $asset"
done

parent=$PWD/.trn
[[ ! -L $parent ]] || fail "Refusing symlink $name stage parent: $parent"
mkdir -p -- "$parent"
stage=$parent/game
if [[ -e $stage || -L $stage ]]; then
    [[ ! -L $stage && -f $stage/.$name-stage ]] || fail "Not a $name stage: $stage"
fi
work=$(mktemp -d -- "$parent/.publish.XXXXXX")
project=$work/game
previous=$work/previous
cleanup() {
    # Restore only if publication has not already moved the candidate into place.
    if [[ -d $previous && -d $project ]]; then
        if [[ -e $stage || -L $stage ]] || ! mv -T -- "$previous" "$stage"; then
            printf 'Could not restore the previous %s stage; it remains at %s\n' "$name" "$previous" >&2
            return 1
        fi
    fi
    rm -rf -- "$work"
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

artifact=$(terrane build .)
configure=$(terrane build configure)
mkdir -p "$project/.godot" "$project/bin"
"$configure" project > "$project/project.godot"
"$configure" extension > "$project/$name.gdextension"
"$configure" "$scene" > "$project/$scene.tscn"
for asset in "$@"; do
    install -D -m 644 -- "$asset" "$project/$asset"
done
install -m 755 -- "$artifact" "$project/bin/lib$name.so"
printf 'res://%s.gdextension\n' "$name" > "$project/.godot/extension_list.cfg"
status=0
godot --headless --path "$project" --import > "$work/import.log" 2>&1 || status=$?
cat -- "$work/import.log" >&2
((status == 0)) || exit "$status"
if grep -Fq -- 'ERROR:' "$work/import.log"; then
    fail "Godot reported errors importing the $name stage."
fi
touch "$project/.$name-stage"
if [[ -d $stage ]]; then mv -T -- "$stage" "$previous"; fi
mv -T -- "$project" "$stage"
printf '%s\n' "$stage"
