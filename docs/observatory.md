# Observatory

![Meridian Observatory: the copper post at noon, its long evening shadow, and the dark terrace at midnight.](../examples/observatory/screenshots/cycle.jpg)

Run the playable [Observatory](../examples/observatory/) from the package root with stock Godot:

```sh
project=$(examples/observatory/build.sh)
godot --path "$project"
```

Watch the post and its shadow as a mean solar day passes in 60 seconds of running simulation. Pause to compare instants: pausing refreshes untouched date and time fields, and leaves any edits in place. The time is **not** the observer's local clock. Changing only longitude and applying it leaves the prime-meridian instant unchanged, even between the minutes shown. Try day 1 at 12:00 at the equator, then keep the time fixed and move halfway around the planet. Try the same high northern latitude a half-year apart to compare the seasons.

The faint values in empty calendar fields are hints from the last pause or Apply. Type a value to apply it—even if it matches the hint—or clear the field to keep that part of the live clock. Applying only a location never rounds the time to a whole minute.

The game starts at **year 1, day 1, 08:00, latitude −75°, longitude 0°**. This southern polar site puts the moon's path in view of the north-facing camera around the equinox. It also lets you see continuous polar night around day 91 and continuous daylight around day 271.

The moon stays exactly opposite the sun, so it rises at sunset and has no independent month or phases. Its light is cool blue-white, with a peak energy just under 5% of the sun's. The terrace can catch its light even when the disk is outside the camera's view. To see the disk above the northern ridge, pause at the startup site and apply **year 1, day 1, 00:00**.

## What runs where

The calendar starts at year 1, day 1, 00:00 at the northern vernal equinox. There are 360 days in a circular orbit and the planet's axis tilts 23.44°. Latitude is positive northward; longitude is positive eastward. At the equator at the equinox, a positive quarter-turn of longitude advances local solar time by six hours without changing the displayed reference time.

The [planet model](../examples/observatory/model/) calculates the sun's direction from the instant and observer coordinates, without asking Godot for the time or replaying intervening days. The [game](../examples/observatory/src/) chooses how that direction affects the sun, sky and ground, including the colors of twilight. Godot renders the geometry and shadows. The reusable [rendering operations](rendering.md) know nothing about dates, latitude, or how long a game day lasts. The sky colors are an artistic lighting model, not an atmospheric simulation.

The [generator](../examples/observatory/configure/) is the source of the scene, project settings and extension descriptor. Rebuild rather than editing the staged Godot project.

## Test the model and the view

```sh
terrane test examples/observatory/model
examples/observatory/playtest/test.sh "$project"
# On a rendering display:
examples/observatory/playtest/test.sh "$project" --capture /tmp/observatory-frames
# Compare the post's shadow with the adjacent lit terrace (requires ImageMagick).
examples/observatory/playtest/check-lighting.sh /tmp/observatory-frames
```

The model tests run without a renderer. The separate [playtest](../examples/observatory/playtest/) drives the playable scene; captures show what the viewport actually rendered, not a color calculated by the test.
