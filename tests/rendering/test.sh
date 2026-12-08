#!/usr/bin/env bash
set -euo pipefail
cd -- "$(dirname -- "$0")"

work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
stage=$work/game
mkdir -p "$stage/.godot" "$stage/bin"
cp game/project.godot game/rendering.gdextension game/test.gd "$stage/"
artifact=$(terrane build .)
install -m 755 "$artifact" "$stage/bin/librendering_test.so"
printf 'res://rendering.gdextension\n' > "$stage/.godot/extension_list.cfg"
XDG_DATA_HOME="$work/data" timeout 15 "${GODOT:-godot}" --headless --path "$stage" --script res://test.gd 2>&1 | tee "$work/runtime.log"
grep -Fxq 'Rendering: runtime contracts passed.' "$work/runtime.log"
if grep -Eq '(^| )ERROR:' "$work/runtime.log"; then
    exit 1
fi
