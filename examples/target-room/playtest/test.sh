#!/usr/bin/env bash
set -euo pipefail
here=$(cd -- "$(dirname -- "$0")" && pwd)
shared=$here/../../../playtest
usage() { echo "Usage: $0 PROJECT_DIR [--capture DIR]" >&2; exit 2; }
(( $# == 1 || $# == 3 )) || usage
project=$(realpath -e -- "$1")
capture=
if (( $# == 3 )); then
    [[ $2 == --capture && -n $3 ]] || usage
    mkdir -p -- "$3"
    capture=$(realpath -e -- "$3")
fi
godot=${GODOT:-godot}
work=$(mktemp -d)
server_pid= peer_pid= other_pid=
cleanup() {
    if [[ -n $peer_pid ]]; then kill "$peer_pid" 2>/dev/null || :; wait "$peer_pid" 2>/dev/null || :; fi
    if [[ -n $other_pid ]]; then kill "$other_pid" 2>/dev/null || :; wait "$other_pid" 2>/dev/null || :; fi
    if [[ -n $server_pid ]]; then kill "$server_pid" 2>/dev/null || :; wait "$server_pid" 2>/dev/null || :; fi
    rm -rf -- "$work"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
artifact=$(terrane build "$here")
install -m755 -- "$artifact" "$work/driver.so"
configure=$(terrane build "$shared/configure")
"$configure" > "$work/driver.gdextension"
server=$(terrane build "$here/../server")
server_args=(127.0.0.1:0)
if [[ -n $capture ]]; then server_args+=(--impaired); fi
"$server" "${server_args[@]}" >"$work/server.log" 2>&1 & server_pid=$!
endpoint=
for (( i=0; i<100; ++i )); do
    endpoint=$(sed -nE 's/^LISTEN (127\.0\.0\.1:[0-9]+)$/\1/p' "$work/server.log")
    [[ -z $endpoint ]] || break
    kill -0 "$server_pid" 2>/dev/null || break
    sleep .05
done
[[ -n $endpoint ]] || { cat "$work/server.log" >&2; exit 1; }
client() {
    local role=$1 dest=$2
    local -a mode=(--headless --max-fps 60)
    if [[ -n $dest ]]; then mode=(--audio-driver Dummy --max-fps 60); fi
    # Do not use --fixed-fps: a server tick is measured in real time.
    export XDG_DATA_HOME="$work/$role-data"
    exec timeout 35 "$godot" --path "$project" "${mode[@]}" --script "$shared/bootstrap.gd" -- "$work/driver.gdextension" "$role" "$endpoint" "$dest"
}
if [[ -n $capture ]]; then first=victim; second=shooter; else first=observer; second=visitor; fi
client "$first" '' >"$work/first.log" 2>&1 & peer_pid=$!
result=0
client "$second" "$capture" >"$work/second.log" 2>&1 & other_pid=$!
wait "$other_pid" || result=1
other_pid=
wait "$peer_pid" || result=1
peer_pid=
cat "$work/first.log" "$work/second.log"
if (( result )) || ! grep -Fxq "Duel playtest passed: $first" "$work/first.log" || ! grep -Fxq "Duel playtest passed: $second" "$work/second.log"; then
    cat "$work/server.log" >&2; exit 1
fi
if [[ -n $capture ]]; then
    # Neither client may manufacture a kill, but both must independently witness this one.
    awk '$1 == "REPORT" && ($7 == "pending" || $7 == "confirmed") {
        shot = $3 ":" $4 ":" $5
        if ($2 == "S") shooter[shot] = 1
        if ($2 == "V") victim[shot] = 1
    } END {
        for (shot in shooter) if (shot in victim) exit 0
        exit 1
    }' "$work/server.log" || { cat "$work/server.log" >&2; echo 'Missing paired hit observations' >&2; exit 1; }
fi
printf 'Two-client duel playtest passed.\n'
