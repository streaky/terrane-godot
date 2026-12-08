#!/usr/bin/env bash
# Exercise the real editor without changing the author's scene, cache or settings.
set -euo pipefail
cd -- "$(dirname -- "$0")"
project=../game
artifact=$(terrane build ..)
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
stage=$work/project
mkdir -p "$stage/.godot" "$stage/addons/panel_check" "$work/config" "$work/data" "$work/cache"
cp "$project/project.godot" "$project"/*.gdextension "$project"/*.tscn "$stage/"
install -D -m 755 "$artifact" "$stage/bin/libpanel.so"
printf 'res://panel.gdextension\n' > "$stage/.godot/extension_list.cfg"
cp editor/{plugin.cfg,roundtrip.gd} "$stage/addons/panel_check/"
cp editor/play.gd "$stage/"
printf '\n[editor_plugins]\nenabled=PackedStringArray("res://addons/panel_check/plugin.cfg")\n' >> "$stage/project.godot"
printf '[gd_scene format=3]\n\n[node name="PanelCheck" type="Node2D"]\n' > "$stage/authoring-check.tscn"
export XDG_CONFIG_HOME=$work/config XDG_DATA_HOME=$work/data XDG_CACHE_HOME=$work/cache
run() {
    local expected=$1; shift
    timeout 45 godot --path "$stage" "$@" > "$work/check.log" 2>&1 || { cat "$work/check.log" >&2; return 1; }
    cat "$work/check.log"
    grep -Fq "$expected" "$work/check.log"
    ! grep -Eq 'ERROR:|panicked' "$work/check.log"
}
# The second editor has no live nodes or resources from the first process.
run 'Panel editor check: saved' --headless --editor res://authoring-check.tscn -- --author
editor_display=(--headless)
if [[ -n ${PANEL_EDITOR_CAPTURE:-} ]]; then
    editor_display=(--single-window --rendering-method gl_compatibility --audio-driver Dummy)
fi
run 'Panel editor check: reopened' "${editor_display[@]}" --editor res://authoring-check.tscn
run 'Played the editor-authored scene' --headless --script res://play.gd
