#!/usr/bin/env bash
set -euo pipefail

fail() { printf '%s\n' "$*" >&2; exit 1; }

[[ $# == 1 ]] || fail 'Usage: package-linux.sh NEW_OUTPUT_DIRECTORY'
[[ ! -e $1 && ! -L $1 ]] || fail "Output already exists: $1"
[[ $(uname -s) == Linux && $(uname -m) == x86_64 ]] || fail 'This bundle requires Linux x86-64.'
output=$(realpath -m -- "$1")
[[ ! -e $output && ! -L $output ]] || fail "Output already exists: $output"
engine=$(command -v -- "${GODOT:-godot}") || fail 'Godot 4.7.2 was not found (set GODOT to its executable).'
engine=$(realpath -- "$engine")
[[ $(head -c 4 -- "$engine") == $'\x7fELF' ]] || fail "GODOT must point to the Linux engine binary: $engine"
version=$("$engine" --version)
[[ $version == 4.7.2.stable.* ]] || fail "Expected stock Godot 4.7.2, found $version."

cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")"
source_root=$(cd ../.. && pwd -P)
separator=$'\x1f'
flags=${CARGO_ENCODED_RUSTFLAGS-}
if [[ ! -v CARGO_ENCODED_RUSTFLAGS && -n ${RUSTFLAGS:-} ]]; then
    # Cargo's plain RUSTFLAGS form splits on whitespace, not shell quoting.
    IFS=$' \t\n\r\v\f' read -r -d '' -a plain_flags <<< "$RUSTFLAGS" || :
    printf -v flags '%s' "${plain_flags[@]/%/$separator}"
    flags=${flags%$separator}
fi
cargo_home=$(realpath -m -- "${CARGO_HOME:-$HOME/.cargo}")
rustup_home=$(realpath -m -- "${RUSTUP_HOME:-$HOME/.rustup}")
flags=${flags:+$flags$separator}
flags+="--remap-path-prefix=$cargo_home=/cargo$separator"
flags+="--remap-path-prefix=$rustup_home=/rustup$separator"
flags+="--remap-path-prefix=$source_root=/terrane-godot"
artifact=$(CARGO_ENCODED_RUSTFLAGS="$flags" terrane build --release .)

# Reserve a new destination, and never retain a partial bundle on failure.
mkdir -- "$output"
trap 'rm -rf -- "$output"' EXIT
mkdir -p -- "$output"/{runtime,licenses,game/{.godot,bin,feedback}}
install -m 755 -- "$engine" "$output/runtime/godot"
install -m 755 -- "$artifact" "$output/game/bin/libround.so"
strip --strip-debug -- "$output/game/bin/libround.so"
install -m 644 -- ../../LICENSE "$output/licenses/Signal-Run-MIT.txt"

# Only runtime assets are selected. Do not copy the editor cache or the dev stage.
install -m 644 -- game/{project.godot,round.gdextension,*.tscn,*.tres} "$output/game/"
install -m 644 -- game/feedback/*.{tscn,tres,res,gdshader} "$output/game/feedback/"
printf 'res://round.gdextension\n' > "$output/game/.godot/extension_list.cfg"

# Ask the exact bundled engine for its embedded notices, without an editor scan.
notices=$(mktemp -d)
trap 'rm -rf -- "$notices" "$output"' EXIT
printf 'config_version=5\n' > "$notices/project.godot"
cat > "$notices/notices.gd" <<'GDSCRIPT'
extends SceneTree

func _initialize() -> void:
	var dir := OS.get_cmdline_user_args()[0]
	var engine_license := Engine.get_license_text()
	var license_info := Engine.get_license_info()
	var copyright_info := Engine.get_copyright_info()
	var authors := Engine.get_author_info()
	if Engine.get_architecture_name() != "x86_64" or engine_license.is_empty() or license_info.is_empty() or copyright_info.is_empty() or authors.is_empty():
		push_error("Expected an x86-64 Godot runtime with embedded notices")
		quit(1)
		return
	var files := {
		"Godot-MIT.txt": engine_license,
		"Godot-third-party.json": JSON.stringify({"copyright": copyright_info, "licenses": license_info}, "  "),
		"Godot-authors.json": JSON.stringify(authors, "  "),
	}
	for filename: String in files:
		var file := FileAccess.open(dir.path_join(filename), FileAccess.WRITE)
		if file == null or not file.store_string(files[filename] + "\n"):
			push_error("Could not write notice: " + filename)
			quit(1)
			return
	quit()
GDSCRIPT
"$output/runtime/godot" --headless --path "$notices" --script "$notices/notices.gd" -- "$output/licenses" >&2
python3 package-notices.py "$artifact" "$output/licenses"

cat > "$output/signal-run" <<'LAUNCHER'
#!/usr/bin/env bash
set -euo pipefail
root=$(dirname -- "$(realpath -- "${BASH_SOURCE[0]}")")
exec "$root/runtime/godot" --path "$root/game" "$@"
LAUNCHER
chmod 755 -- "$output/signal-run"
rm -rf -- "$notices"
trap - EXIT
printf '%s\n' "$output"
