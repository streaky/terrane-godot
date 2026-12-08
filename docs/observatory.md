# Observatory

![Meridian Observatory: the copper post at noon, its long evening shadow, and the dark terrace at midnight.](../examples/observatory/screenshots/cycle.jpg)

Run the playable [Observatory](../examples/observatory/) from the package root with stock Godot:

```sh
project=$(examples/observatory/build.sh)
godot --path "$project"
```

Watch the post and its shadow as a mean solar day passes in 60 seconds of running simulation. Pause to compare instants. Enter the fictional year, day of year, hour and minute at the prime meridian, and observer latitude and longitude, then apply the change. The time is **not** the observer's local clock: change just longitude to see a different part of the world at the same instant. Try day 1 at 12:00 at the equator, then keep the time fixed and move halfway around the planet. Try the same high northern latitude a half-year apart to compare the seasons.

The moon stays exactly opposite the sun, so it rises at sunset and has no independent month or phases. Its light is cool blue-white, with a peak energy just under 5% of the sun's. The terrace can catch its light even when the disk is outside the camera's view. To see the disk above the northern ridge, pause and apply **year 1, day 1, 00:00, latitude −75°, longitude 0°**.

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
