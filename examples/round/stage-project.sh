#!/usr/bin/env bash
set -euo pipefail
round=$(cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
stage=$(realpath -m -- "$1")
binary=${2:-}
if [[ $stage == "$round/game" || $stage == "$round/game/"* ]]; then
    printf 'Stage outside the authored Signal Run project: %s\n' "$stage" >&2
    exit 2
fi
mkdir -p -- "$stage"
shopt -s nullglob dotglob
entries=("$stage"/*)
if ((${#entries[@]})); then
    printf 'Signal Run staging requires an empty directory: %s\n' "$stage" >&2
    exit 2
fi
shopt -u dotglob nullglob

# A second build must not rewrite the cached generator while it is executing.
exec {generator_lock}<"$round/generator"
flock "$generator_lock"
generator=$(terrane build "$round/generator")
stage_asset() {
    local file
    file=$("$generator" "$1-path")
    file=$stage/${file#res://}
    mkdir -p -- "$(dirname -- "$file")"
    "$generator" "$1" > "$file"
}

# Keep the engine-native sample data and shader; the generator authors the project.
mkdir -p -- "$stage/feedback"
install -m 644 -- "$round"/game/feedback/*.{res,gdshader} "$stage/feedback/"
for asset in project title room result interface audio-buses animation-clips animation-scanner \
    music pickup-chime relay-light relay-lights relay theme; do
    stage_asset "$asset"
done

# The embedded executable registers Terrane classes and behaviors itself.
if [[ $binary ]]; then
    stage_asset extension
    library=$("$generator" library-path)
    staged_library=$stage/${library#res://}
    install -D -m 755 -- "$binary" "$staged_library"
    if [[ ${3:-} == --strip ]]; then
        strip --strip-debug -- "$staged_library"
    fi
    mkdir -p -- "$stage/.godot"
    "$generator" extension-path > "$stage/.godot/extension_list.cfg"
    printf '\n' >> "$stage/.godot/extension_list.cfg"
fi
