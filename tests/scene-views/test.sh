#!/usr/bin/env bash
set -euo pipefail
cd -- "$(dirname -- "$0")"

# Keep Terrane's build caches warm; hold the lock through the negative checks
# because they temporarily replace inputs in the same staged gameplay package.
exec {lock}<"$PWD"
flock "$lock"
proof=$PWD/.trn/proof
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
mkdir -p "$proof/src"
stage=$work/game
mkdir -p "$stage/.godot" "$stage/bin"
cp -R game/. "$stage/"

configure=$(terrane build generator)
"$configure" scene > "$stage/generated.tscn"
"$configure" view > "$work/view.trn"
"$configure" view-without-play > "$work/view-without-play.trn"
cp package.toml "$proof/"
cp src/main.trn "$work/view.trn" "$proof/src/"
artifact=$(terrane build "$proof")
install -m 755 "$artifact" "$stage/bin/libscene_views_test.so"
printf 'res://views.gdextension\n' > "$stage/.godot/extension_list.cfg"
XDG_DATA_HOME="$work/data" timeout 15 "${GODOT:-godot}" --headless --path "$stage" --script res://test.gd 2>&1 | tee "$work/runtime.log"
grep -Fxq 'Scene views: runtime contracts passed.' "$work/runtime.log"
if grep -Eq '(^| )ERROR:' "$work/runtime.log"; then
    exit 1
fi

reject_member() {
    local member=$1 expected
    expected=$(printf 'error[T0055]: `menu-view` has no instance member `%s`' "$member")
    if terrane check "$proof" > "$work/check.log" 2>&1; then
        printf 'Expected an invalid scene view member to fail: %s\n' "$member" >&2
        exit 1
    fi
    if ! awk -v expected="$expected" 'index($0, "src/main.trn:") && index($0, expected) { found = 1 } END { exit !found }' "$work/check.log"; then
        cat "$work/check.log" >&2
        printf 'Expected member diagnostic: %s\n' "$expected" >&2
        exit 1
    fi
}

# Delete a declaration through the generator, keeping its binder valid.
restore_proof() {
    cp src/main.trn "$work/view.trn" "$proof/src/"
    rm -rf -- "$work"
}
trap restore_proof EXIT
cp "$work/view-without-play.trn" "$proof/src/view.trn"
reject_member play
# Keep the declaration intact but misspell a use in gameplay.
cp "$work/view.trn" "$proof/src/view.trn"
sed 's/view\.play\.focus;/view.paly.focus;/' src/main.trn > "$proof/src/main.trn"
reject_member paly
printf 'Scene views: both invalid member references rejected.\n'
