#!/usr/bin/env bash
# Atomically publish one command's stdout in the staging area.
set -euo pipefail
target=$1
shift
stage=$(dirname -- "$target")
mkdir -p -- "$stage"
scene=$(mktemp "$stage/.motion.XXXXXX")
receipt=
trap 'rm -f -- "$scene" ${receipt:+"$receipt"}' EXIT
"$@" > "$scene"
stamp=$stage/.$(basename -- "$target")-staged.sha256
# Preserve receipts from the original scene-only build.
if [[ ${target##*/} == motion.tscn ]]; then stamp=$stage/.motion-staged.sha256; fi
pending=$stamp.pending
pending_scene=$pending.scene
# Serialize publishers without writing a lock file into the project.
exec {stage_lock}<"$stage"
flock "$stage_lock"
if [[ -e "$target" || -L "$target" ]]; then
    known_stage=false
    if [[ ! -L "$target" && -f "$target" ]]; then
        current=
        if [[ ! -L "$pending_scene" && "$target" -ef "$pending_scene" ]]; then
            if [[ -f "$pending" && ! -L "$pending" ]]; then
                current=$(sha256sum < "$target")
                if [[ $current == "$(<"$pending")" ]]; then
                    # The scene was installed, but its receipt was not committed.
                    mv -fT -- "$pending" "$stamp"
                fi
            fi
            if [[ ! -e "$pending" && ! -L "$pending" ]]; then
                # Publication committed; only journal cleanup was interrupted.
                rm -f -- "$pending_scene"
            fi
        fi
        # A matching pre-existing scene needs no write, including upgrades from
        # the earlier build script that did not leave an ownership stamp.
        if cmp -s -- "$scene" "$target"; then
            exit 0
        fi
        if [[ -f "$stamp" && ! -L "$stamp" && ${current:-$(sha256sum < "$target")} == "$(<"$stamp")" ]]; then
            known_stage=true
        fi
    fi
    if [[ $known_stage != true ]]; then
        printf 'refusing to overwrite an unrecognized staged file: %s\n' "$target" >&2
        exit 1
    fi
fi
receipt=$(mktemp "$stage/.motion-receipt.XXXXXX")
sha256sum < "$scene" > "$receipt"
chmod 644 "$scene"
# Keep the committed receipt until the new scene is in place. The hard link
# ties the pending receipt to the actual publication, not merely equal bytes.
ln -fT -- "$scene" "$pending_scene"
mv -fT -- "$receipt" "$pending"
mv -fT -- "$scene" "$target"
mv -fT -- "$pending" "$stamp"
rm -f -- "$pending_scene"
