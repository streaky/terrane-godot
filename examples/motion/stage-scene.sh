#!/usr/bin/env bash
# Both callers pass their disposable .trn/game directory. Never write to game/.
set -euo pipefail
motion_dir=$(cd -- "$(dirname -- "$0")" && pwd)
stage=$1
shift
if (( $# > 1 )) || [[ $# == 1 && $1 != --authored ]]; then
    printf 'usage: build.sh [--authored]\n' >&2
    exit 2
fi

scene=$(mktemp "$stage/.motion.XXXXXX")
trap 'rm -f -- "$scene"' EXIT
if [[ ${1-} == --authored ]]; then
    cat "$motion_dir/game/motion.tscn" > "$scene"
else
    terrane run "$motion_dir/generator" > "$scene"
fi
target=$stage/motion.tscn
stamp=$stage/.motion-staged.sha256
if [[ -e "$target" || -L "$target" ]]; then
    known_stage=false
    if [[ ! -L "$target" && -f "$target" ]]; then
        # A matching pre-existing scene needs no write, including upgrades from
        # the earlier build script that did not leave an ownership stamp.
        if cmp -s -- "$scene" "$target"; then
            exit 0
        fi
        if [[ -f "$stamp" && ! -L "$stamp" && $(sha256sum < "$target") == "$(<"$stamp")" ]]; then
            known_stage=true
        fi
    fi
    if [[ $known_stage != true ]]; then
        printf 'refusing to overwrite an unrecognized staged scene: %s\n' "$target" >&2
        exit 1
    fi
fi
checksum=$(sha256sum < "$scene")
chmod 644 "$scene"
mv -fT -- "$scene" "$target"
printf '%s\n' "$checksum" > "$scene"
mv -fT -- "$scene" "$stamp"
