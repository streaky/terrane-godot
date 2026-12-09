# First-person Target Room

![A bolt continues toward the amber diamond after the player has strafed and turned the crosshair away.](../examples/target-room/screenshots/flight.png)

From the `terrane-godot` package root:

```sh
project=$(examples/target-room/build.sh)
godot --path "$project"
```

Use **WASD** to move, move the mouse to look, and **left-click** to send a pulse. The first click captures the pointer without firing. **Escape** releases it; click once to capture it again. Press **R** while captured to reset the room.

Tag the amber panels to turn them blue. Try firing at the diamond from the starting position, then step sideways and aim again. The exposed edge of the diamond and the pillar in front of its center belong to different collision bodies.

## What counts as a hit?

The [game](../examples/target-room/src/) launches a visible bolt along the crosshair. Try firing at an exposed receiver, then strafing and turning before the bolt arrives. The bolt keeps its launch direction in the room; only your next shot uses the new aim. Several bolts can be in flight together.

Each physics tick, the bolt travels at 16 world units per second and checks only the segment it crosses that tick. The [world ray API](world-query.md) finds the nearest panel or piece of cover on that segment, excluding the player. The receiver changes color on contact, not on click. A bolt that travels 32 units without contact disappears; resetting the room clears any bolts still in flight.

Mouse capture, relative movement, character collision and ray queries are reusable engine operations. The [scene generator](../examples/target-room/configure/) owns the room layout and targets. Which hits change color, how to aim and when to count a tag are all ordinary Terrane game rules.

## Run the playtest

```sh
examples/target-room/playtest/test.sh "$project"
# On a rendering display:
examples/target-room/playtest/test.sh "$project" --capture /tmp/target-room-frames
```

The [playtest](../examples/target-room/playtest/) runs without a display to check the room and ensure an uncaptured click doesn't fire. The display run uses real pointer capture: it exercises interruption and recapture, fires into cover, then clears the pillar and turns away while a bolt travels to the diamond. The [keyboard fixture](../tests/keyboard-input/) checks layout-sensitive input separately, and the [world-ray fixture](../tests/rigid-physics/) checks collision without a renderer.
