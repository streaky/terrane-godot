#!/usr/bin/env bash
# Compare rendered patches, not the game's reported time or engine properties.
set -euo pipefail
dir=${1:?pass the directory produced by --capture}
patch() { magick "$dir/$1.png" -crop "$2" +repage -alpha off -colorspace gray -format '%[fx:mean]' info:; }
for phase in noon evening midnight polar-moon; do
    [[ $(identify -format '%wx%h' "$dir/$phase.png") == 1200x720 ]] || {
        echo "Expected a 1200x720 survey terrace capture: $phase" >&2; exit 1;
    }
done
# At 17:00 the post casts a long shadow east across this strip; the adjacent
# deck (same material) is lit. At noon neither patch contains that shadow.
shadow=7x3+787+448
deck=7x3+787+419
sky=9x9+600+110
# At the southern site the disk clears the northern ridge and the post's
# moon-shadow falls toward the camera. Compare it with the same salt deck.
rgb=$(magick "$dir/polar-moon.png" -crop 5x5+568+516 +repage -scale 1x1 -format '%[fx:r] %[fx:b]' info:)
read -r red blue <<< "$rgb"
awk -v ns="$(patch noon "$shadow")" -v nd="$(patch noon "$deck")" \
    -v disc="$(patch polar-moon 5x5+598+38)" -v lunarSky="$(patch polar-moon "$sky")" \
    -v ls="$(patch polar-moon 5x5+519+516)" -v ld="$(patch polar-moon 5x5+568+516)" -v red="$red" -v blue="$blue" \
    -v es="$(patch evening "$shadow")" -v ed="$(patch evening "$deck")" \
    -v md="$(patch midnight "$deck")" -v ny="$(patch noon "$sky")" -v my="$(patch midnight "$sky")" '
BEGIN {
    if (!(nd < 0.94 && ns < 0.94 && ns > nd * 0.85 && es < ed * 0.7 && md < nd * 0.35 && my < ny * 0.35)) {
        printf "Unexpected lighting: noon strip/deck %.3f/%.3f, evening %.3f/%.3f; midnight deck %.3f; noon/midnight sky %.3f/%.3f\n", ns, nd, es, ed, md, ny, my > "/dev/stderr"
        exit 1
    }
    if (!(disc > 0.55 && lunarSky < 0.15 && ls < ld * 0.8 && blue > red * 1.3)) {
        printf "Expected a bright lunar disk and a cool cast shadow: disk/sky %.3f/%.3f, shadow/deck %.3f/%.3f, red/blue %.3f/%.3f\n", disc, lunarSky, ls, ld, red, blue > "/dev/stderr"
        exit 1
    }
    print "Rendered terrace: unclipped noon deck, long evening shadow, darker midnight sky and ground, and a visible lunar disk casting a cool shadow."
}'
