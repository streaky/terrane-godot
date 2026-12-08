#!/usr/bin/env bash
# Compare rendered patches, not the game's reported time or engine properties.
set -euo pipefail
dir=${1:?pass the directory produced by --capture}
patch() { magick "$dir/$1.png" -crop "$2" +repage -alpha off -colorspace gray -format '%[fx:mean]' info:; }
for phase in noon evening midnight; do
    [[ $(identify -format '%wx%h' "$dir/$phase.png") == 1200x720 ]] || {
        echo "Expected a 1200x720 survey terrace capture: $phase" >&2; exit 1;
    }
done
# At 17:00 the post casts a long shadow east across this strip; the adjacent
# deck (same material) is lit. At noon neither patch contains that shadow.
shadow=7x3+787+448
deck=7x3+787+419
sky=9x9+600+110
awk -v ns="$(patch noon "$shadow")" -v nd="$(patch noon "$deck")" \
    -v es="$(patch evening "$shadow")" -v ed="$(patch evening "$deck")" \
    -v md="$(patch midnight "$deck")" -v ny="$(patch noon "$sky")" -v my="$(patch midnight "$sky")" '
BEGIN {
    if (!(ns > nd * 0.85 && es < ed * 0.7 && md < nd * 0.35 && my < ny * 0.35)) {
        printf "Unexpected lighting: noon strip/deck %.3f/%.3f, evening %.3f/%.3f; midnight deck %.3f; noon/midnight sky %.3f/%.3f\n", ns, nd, es, ed, md, ny, my > "/dev/stderr"
        exit 1
    }
    print "Rendered terrace: evening shadow crosses the deck; both sky and unshadowed ground darken at night."
}'
