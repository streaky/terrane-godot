#!/usr/bin/env bash
set -euo pipefail

# Build the local Linux embedding runtime. stdout is the absolute library path.
if [[ $(uname -s) != Linux ]]; then
    echo 'The libgodot build requires Linux.' >&2
    exit 1
fi
if (( $# )); then
    echo "Usage: [GODOT_BUILD_JOBS=N] $0" >&2
    exit 2
fi
for command in clang clang++ ld.lld python3 pkg-config curl flock sha256sum tar; do
    if ! command -v "$command" >/dev/null; then
        echo "The libgodot build requires $command on PATH." >&2
        exit 1
    fi
done

package_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
cache=$package_dir/.trn/engine
revision=ed1daf0bf001b61586d9930840f2f1394092c079 # 4.7.2-stable
archive=$cache/godot-$revision.tar.gz
source_dir=$cache/godot-$revision
wheel=$cache/scons-4.10.1-py3-none-any.whl
scons_dir=$cache/scons-4.10.1
library=$cache/libgodot.so
mkdir -p -- "$cache"
exec 9>"$cache/build.lock"
flock 9

stage=
download=
trap '[[ -z $stage ]] || rm -rf -- "$stage"; [[ -z $download ]] || rm -f -- "$download"' EXIT

fetch() {
    local url=$1 path=$2 digest=$3
    if [[ ! -f $path ]]; then
        download=$(mktemp "$cache/download.XXXXXXXX")
        curl --fail --silent --show-error --location --retry 2 --output "$download" "$url" >&2
        printf '%s  %s\n' "$digest" "$download" | sha256sum --check --status
        mv -- "$download" "$path"
        download=
    elif ! printf '%s  %s\n' "$digest" "$path" | sha256sum --check --status; then
        printf 'Checksum mismatch: %s (remove the invalid cached file and retry).\n' "$path" >&2
        return 1
    fi
}

if [[ ! -d $source_dir ]]; then
    fetch "https://codeload.github.com/godotengine/godot/tar.gz/$revision" "$archive" \
        e607e9985e1c201bc9cdc1aec8a120f0c3f53b9603f1f828e2b748534a2471ef
    stage=$(mktemp -d "$cache/source.XXXXXXXX")
    tar -xzf "$archive" --strip-components=1 -C "$stage"
    mv -- "$stage" "$source_dir"
    stage=
fi
# The pinned archive does not contain custom.py. Godot would execute it even
# with explicit flags, so refuse local additions instead of silently using them.
if [[ -e $source_dir/custom.py || -L $source_dir/custom.py ]]; then
    printf "Unexpected Godot build configuration '%s'; move it out of the cached source tree before building.\n" "$source_dir/custom.py" >&2
    exit 1
fi
if [[ ! -d $scons_dir ]]; then
    fetch https://files.pythonhosted.org/packages/ce/bf/931fb9fbb87234c32b8b1b1c15fba23472a10777c12043336675633809a7/scons-4.10.1-py3-none-any.whl \
        "$wheel" bd9d1c52f908d874eba92a8c0c0a8dcf2ed9f3b88ab956d0fce1da479c4e7126
    stage=$(mktemp -d "$cache/scons.XXXXXXXX")
    python3 -I -m zipfile -e "$wheel" "$stage"
    mv -- "$stage" "$scons_dir"
    stage=
fi

# Leave capacity for the linker and other processes. Jobs can be overridden
# explicitly for memory-limited containers or shared build hosts.
jobs=${GODOT_BUILD_JOBS:-}
if [[ -z $jobs ]]; then
    jobs=$(awk '/^MemAvailable:/ { print int($2 / (2 * 1024 * 1024)); exit }' /proc/meminfo)
    cpus=$(nproc)
    (( jobs <= cpus )) || jobs=$cpus
    (( jobs >= 1 )) || jobs=1
elif [[ ! $jobs =~ ^[1-9][0-9]*$ ]]; then
    echo 'GODOT_BUILD_JOBS must be a positive integer.' >&2
    exit 2
fi

# Keep project/scene overrides available on the export template. Keep 3D/XR
# core classes even for 2D games: godot-rust eagerly resolves their methods.
flags=(
    platform=linuxbsd target=template_debug library_type=shared_library
    precision=single threads=yes deprecated=yes
    disable_3d=no disable_xr=no
    use_llvm=yes linker=lld optimize=size lto=none debug_symbols=no
    disable_path_overrides=no
    x11=yes wayland=no opengl3=yes vulkan=no use_sowrap=yes
    accesskit=no speechd=no sdl=no
    modules_enabled_by_default=no module_gdscript_enabled=yes
    module_godot_physics_2d_enabled=yes module_text_server_fb_enabled=yes
    module_freetype_enabled=yes module_svg_enabled=yes
    scu_build=yes scu_limit=8 extra_suffix=terrane
)

# Keep native tool and pkg-config discovery, but isolate SCons from the caller's
# flags, caches, version overrides and user/site configuration.
build_env=(env -i "PATH=$PATH" "BUILD_NAME=custom_build" "GODOT_VERSION_STATUS=stable")
if [[ -v PKG_CONFIG_PATH ]]; then
    build_env+=("PKG_CONFIG_PATH=$PKG_CONFIG_PATH")
fi
cd -- "$source_dir"
"${build_env[@]}" python3 -I -c 'import sys; sys.path.insert(0, sys.argv.pop(1)); import SCons.Script; SCons.Script.main()' \
    "$scons_dir" --no-site-dir -j "$jobs" "${flags[@]}" >&2

shopt -s nullglob
outputs=(bin/libgodot.linuxbsd.template_debug.*.terrane.so)
if (( ${#outputs[@]} != 1 )); then
    echo 'SCons did not produce exactly one Terrane libgodot shared library.' >&2
    exit 1
fi
ln -sfn -- "${source_dir##*/}/${outputs[0]}" "$library"
printf '%s\n' "$library"
