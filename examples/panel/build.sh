#!/usr/bin/env bash
# Install the extension into the editable project, without copying its sources.
set -euo pipefail
cd -- "$(dirname -- "$0")"
artifact=$(terrane build .)
mkdir -p game/bin game/.godot
install -m 755 "$artifact" game/bin/libpanel.so
# Make the extension available to the runtime even before an editor import.
extension_list=game/.godot/extension_list.cfg
if [[ ! -f "$extension_list" ]] || ! grep -Fxq 'res://panel.gdextension' "$extension_list"; then
    printf 'res://panel.gdextension\n' >> "$extension_list"
fi
printf '%s\n' "$PWD/game"
