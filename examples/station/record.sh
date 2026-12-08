#!/usr/bin/env bash
# Six seconds covers both mount handoffs and the rover's two route legs.
set -euo pipefail
cd -- "$(dirname -- "$0")"
project=$(./build.sh)
mkdir -p videos
work=$(mktemp -d "$PWD/videos/.record-XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT

frames=360
godot --path "$project" --fixed-fps 60 --quit-after "$frames" --write-movie "$work/station.avi"
ffmpeg -nostdin -loglevel error -xerror -i "$work/station.avi" -map 0:v:0 -an \
    -c:v libx264 -crf 18 -pix_fmt yuv420p -movflags +faststart "$work/survey-station.mp4"
actual=$(ffprobe -v error -select_streams v:0 -show_entries stream=nb_frames \
    -of default=noprint_wrappers=1:nokey=1 "$work/survey-station.mp4")
if [[ "$actual" != "$frames" ]]; then
    printf 'Incomplete Survey Station movie: expected %s frames, encoded %s.\n' "$frames" "${actual:-none}" >&2
    exit 1
fi
mv -- "$work/survey-station.mp4" videos/survey-station.mp4
printf 'Recorded %s/videos/survey-station.mp4\n' "$PWD"
