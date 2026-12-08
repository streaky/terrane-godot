#!/usr/bin/env bash
# Record the real round test, including the engine's stereo mix.
set -euo pipefail
cd -- "$(dirname -- "$0")"
project=$(./build.sh)
mkdir -p videos
work=$(mktemp -d "$PWD/videos/.record-XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT

./playtest/test.sh "$project" --movie "$work/round.avi" | tee "$work/movie.log"
# The playtest must pass, but its exact length depends on when the timeline
# completes. Compare the MP4 with Godot's final rendered frame count.
frames=$(awk '/^[1-9][0-9]* frames at 60 FPS \(movie length:/ { print $1 }' "$work/movie.log")
if [[ ! "$frames" =~ ^[1-9][0-9]*$ ]]; then
    printf 'Signal Run movie did not report a completed recording.\n' >&2
    exit 1
fi
ffmpeg -nostdin -loglevel error -xerror -i "$work/round.avi" -map 0:v:0 -map 0:a:0 \
    -c:v libx264 -crf 18 -pix_fmt yuv420p -c:a aac -b:a 160k \
    -movflags +faststart "$work/signal-run.mp4"
actual=$(ffprobe -v error -select_streams v:0 -show_entries stream=nb_frames \
    -of default=noprint_wrappers=1:nokey=1 "$work/signal-run.mp4")
if [[ "$actual" != "$frames" ]]; then
    printf 'Incomplete Signal Run movie: expected %s frames, encoded %s.\n' "$frames" "${actual:-none}" >&2
    exit 1
fi
mv -- "$work/signal-run.mp4" videos/signal-run.mp4
printf 'Recorded %s/videos/signal-run.mp4\n' "$PWD"
