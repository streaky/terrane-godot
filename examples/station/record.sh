#!/usr/bin/env bash
# Six seconds covers both mount handoffs and the rover's two route legs.
set -euo pipefail
cd -- "$(dirname -- "$0")"
project=$(./build.sh)
mkdir -p videos
work=$(mktemp -d "$PWD/videos/.record-XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT

godot --path "$project" --fixed-fps 60 --quit-after 360 --write-movie "$work/station.avi"
ffmpeg -nostdin -loglevel error -i "$work/station.avi" -map 0:v:0 -an \
    -c:v libx264 -crf 18 -pix_fmt yuv420p -movflags +faststart "$work/survey-station.mp4"
mv -- "$work/survey-station.mp4" videos/survey-station.mp4
printf 'Recorded %s/videos/survey-station.mp4\n' "$PWD"
