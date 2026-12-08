#!/usr/bin/env bash
# Stage in a disposable directory; an empty binary selects embedded startup.
set -euo pipefail
motion=$(cd -- "$(dirname -- "$0")" && pwd)
stage=$(realpath -m -- "$1")
binary=$2
shift 2
scene=generated project=generated extension=generated
for option do
    case $option in
        --authored) scene=authored ;;
        --authored-project) project=authored ;;
        --authored-extension) extension=authored ;;
        *) printf 'unknown Motion build option: %s\n' "$option" >&2; exit 2 ;;
    esac
done
if [[ $stage == "$motion/game" || $stage == "$motion/game/"* ]]; then
    printf 'stage outside the authored game directory\n' >&2; exit 2
fi
if [[ ! $binary && $extension == authored ]]; then
    printf 'the embedded host does not load an extension descriptor\n' >&2; exit 2
fi
if [[ ! $binary && -s "$stage/.godot/extension_list.cfg" ]]; then
    printf 'use a separate embedded stage without registered extensions\n' >&2; exit 2
fi
# Resolve logical paths from the same description used to write the project
# settings and descriptor, rather than retyping their targets in shell.
generator=$(terrane build "$motion/generator")
scene_path=$("$generator" scene-path)
mkdir -p -- "$stage/.godot"
publish=$motion/publish-file.sh
stage_artifact() {
    local mode=$1 destination=$2 selector=$3 source=$4
    if [[ $mode == authored ]]; then
        "$publish" "$stage/$destination" cat -- "$motion/game/$source"
    else
        "$publish" "$stage/$destination" "$generator" "$selector"
    fi
}
stage_artifact "$scene" "${scene_path#res://}" scene motion.tscn
stage_artifact "$project" project.godot project project.godot
"$publish" "$stage/arrival.tscn" cat -- "$motion/game/arrival.tscn"
if [[ $binary ]]; then
    descriptor=motion.gdextension
    stage_artifact "$extension" "$descriptor" extension "$descriptor"
    library=$("$generator" library-path)
    install -D -m 755 -- "$binary" "$stage/${library#res://}"
    printf 'res://%s\n' "$descriptor" > "$stage/.godot/extension_list.cfg"
fi
