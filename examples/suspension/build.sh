#!/usr/bin/env bash
# Build into a private sibling before replacing our own disposable project.
set -euo pipefail
cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")"
exec {lock}<"$PWD"
flock "$lock"
fail() { printf '%s\n' "$*" >&2; exit 1; }

parent=$PWD/.trn
[[ ! -L $parent ]] || fail "Refusing symlink suspension stage parent: $parent"
mkdir -p -- "$parent"
stage=$parent/game
if [[ -e $stage || -L $stage ]]; then
    [[ ! -L $stage && -f $stage/.suspension-stage ]] ||
        fail "Not a suspension stage: $stage"
fi
work=$(mktemp -d -- "$parent/.publish.XXXXXX")
project=$work/game
previous=$work/previous
cleanup() {
    # A candidate still in the work directory has not been published.
    if [[ -d $previous && -d $project ]]; then
        if [[ -e $stage || -L $stage ]] || ! mv -T -- "$previous" "$stage"; then
            printf 'Could not restore the previous suspension stage; it remains at %s\n' "$previous" >&2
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
"$configure" extension > "$project/suspension.gdextension"
"$configure" playground > "$project/playground.tscn"
install -m 755 -- "$artifact" "$project/bin/libsuspension.so"
printf 'res://suspension.gdextension\n' > "$project/.godot/extension_list.cfg"
status=0
godot --headless --path "$project" --import > "$work/import.log" 2>&1 || status=$?
cat -- "$work/import.log" >&2
((status == 0)) || exit "$status"
if grep -Fq -- 'ERROR:' "$work/import.log"; then
    fail 'Godot reported errors importing the suspension stage.'
fi
touch "$project/.suspension-stage"
if [[ -d $stage ]]; then mv -T -- "$stage" "$previous"; fi
mv -T -- "$project" "$stage"
printf '%s\n' "$stage"
