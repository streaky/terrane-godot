#!/usr/bin/env bash
# Record the real round test, including the engine's stereo mix.
set -euo pipefail
cd -- "$(dirname -- "$0")"
project=$(./build.sh)
mkdir -p videos
work=$(mktemp -d "$PWD/videos/.record-XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT

godot --path "$project" --fixed-fps 60 --write-movie "$work/round.avi" \
    --script res://tests/round.gd
ffmpeg -nostdin -loglevel error -i "$work/round.avi" -map 0:v:0 -map 0:a:0 \
    -c:v libx264 -crf 18 -pix_fmt yuv420p -c:a aac -b:a 160k \
    -movflags +faststart "$work/signal-run.mp4"
mv -- "$work/signal-run.mp4" videos/signal-run.mp4
printf 'Recorded %s/videos/signal-run.mp4\n' "$PWD"
