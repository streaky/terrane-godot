#!/usr/bin/env bash
# Import the glTF with stock Godot in the staged project, never in game/.
set -euo pipefail
cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")"
station=$PWD
default_stage=$station/.trn/game
requested=${STATION_STAGE:-$default_stage}
stage=$(realpath -ms -- "$requested")

fail() { printf '%s\n' "$*" >&2; exit 1; }

# Do not replace a directory reached through a symlink alias.
[[ $stage == "$(realpath -m -- "$requested")" && ! -L $stage ]] ||
    fail "Refusing symlink Station stage path: $requested"
if [[ $stage == / || $station == "$stage" || $station == "$stage/"* ||
      ( $stage == "$station/"* && $stage != "$station/.trn/"* ) ]]; then
    fail "Choose a Station stage outside its source tree or under its .trn directory: $stage"
fi

# Both Terrane builds use checkout-local outputs. Serialize Station builds
# through import and publication without writing a lock into the stage.
exec {build_lock}<"$station"
flock "$build_lock"

check_stage() {
    [[ ! -L $stage ]] || fail "Refusing symlink Station stage: $stage"
    [[ -e $stage ]] || return 0
    [[ -d $stage ]] || fail "Station stage is not a directory: $stage"
    [[ -r $stage && -x $stage ]] || fail "Cannot inspect the Station stage: $stage"
    [[ -f $stage/.station-stage && ! -L $stage/.station-stage ]] && return 0
    # Adopt the old default stage, which predates the ownership marker.
    [[ $stage == "$default_stage" && -f $stage/project.godot &&
        -f $stage/station.gdextension && -f $stage/bin/libstation.so ]] && return 0
    local -a entries
    shopt -s dotglob nullglob
    entries=("$stage"/*)
    shopt -u dotglob nullglob
    ((${#entries[@]} == 0)) || fail "Refusing to replace a nonempty, unrecognized Station stage: $stage"
}

check_stage
parent=$(dirname -- "$stage")
mkdir -p -- "$parent"
work=$(mktemp -d -- "$parent/.station-stage.XXXXXX")
candidate=$work/game
previous=$work/previous
cleanup() {
    # If the old stage was moved aside but publication did not finish, put it
    # back. Keep the backup intact if another process occupied its original path.
    if [[ -d $previous && -d $candidate ]]; then
        if [[ -e $stage || -L $stage ]] || ! mv -T -- "$previous" "$stage"; then
            printf 'Could not restore the previous Station stage; it remains at %s\n' "$previous" >&2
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
mkdir -p -- "$candidate/.godot" "$candidate/bin"
cp -R -- game/models game/tests "$candidate/"
"$configure" project > "$candidate/project.godot"
"$configure" extension > "$candidate/station.gdextension"
for scene in station navigation monitor; do
    "$configure" "$scene" > "$candidate/$scene.tscn"
done
install -m 755 -- "$artifact" "$candidate/bin/libstation.so"
printf 'res://station.gdextension\n' > "$candidate/.godot/extension_list.cfg"
status=0
godot --headless --path "$candidate" --import > "$work/import.log" 2>&1 || status=$?
cat -- "$work/import.log" >&2
((status == 0)) || exit "$status"
if grep -Fq -- 'ERROR:' "$work/import.log"; then
    fail 'Godot reported errors importing the Station stage.'
fi
touch -- "$candidate/.station-stage"

check_stage
if [[ -e $stage ]]; then
    mv -T -- "$stage" "$previous"
fi
mv -T -- "$candidate" "$stage"
printf '%s\n' "$stage"
