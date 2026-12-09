# First-person Target Room

![A bolt continues toward the amber diamond after the player has strafed and turned the crosshair away.](../examples/target-room/screenshots/flight.png)

From the `terrane-godot` package root:

```sh
project=$(examples/target-room/build.sh)
godot --path "$project"
```

The first click captures the pointer without firing. Press **R** while captured to reset the room.
Use **WASD** to move, move the mouse to look, and **left-click** to send a pulse. **Escape** releases the pointer; click once to capture it again without firing. Tag the amber panels to turn them blue. Try tagging the panel behind the pillar from the starting position, then step sideways and aim again. The exposed edge of a panel and the cover in front of its center belong to different collision bodies.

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

The [playtest](../examples/target-room/playtest/) has two paths. Godot's headless backend cannot capture a mouse, so the default run checks the room and ensures that an uncaptured click doesn't tag anything. On a display, the capture run drives real pointer and keyboard events: first a blocked pulse, then a pulse on the same panel after clearing cover. The [world-ray fixture](../tests/rigid-physics/) checks the collision query independently of the renderer.
