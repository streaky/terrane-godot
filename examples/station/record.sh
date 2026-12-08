#!/usr/bin/env bash
# Record both dispatch outcomes and replay through the input-driven playtest.
set -euo pipefail
cd -- "$(dirname -- "$0")"
project=$(./build.sh)
mkdir -p videos
work=$(mktemp -d "$PWD/videos/.record-XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT

./playtest/test.sh "$project" --movie "$work/station.avi" --capture "$work"
ffmpeg -nostdin -loglevel error -xerror -i "$work/station.avi" -map 0:v:0 -an \
    -c:v libx264 -crf 18 -pix_fmt yuv420p -movflags +faststart "$work/survey-station.mp4"
actual=$(ffprobe -v error -select_streams v:0 -show_entries stream=nb_frames \
    -of default=noprint_wrappers=1:nokey=1 "$work/survey-station.mp4")
if [[ ! "$actual" =~ ^[0-9]+$ ]] || (( actual < 300 )); then
    printf 'Incomplete Survey Station movie: encoded %s frames.\n' "${actual:-none}" >&2
    exit 1
fi
mv -- "$work/survey-station.mp4" videos/survey-station.mp4
install -m 644 -- "$work/delivered.png" screenshots/station.png
printf 'Recorded %s/videos/survey-station.mp4\n' "$PWD"
