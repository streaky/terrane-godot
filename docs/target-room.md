# First-person Target Room

![The diamond receiver turns blue after the player steps clear of the pillar.](../examples/target-room/screenshots/tagged.png)

From the `terrane-godot` package root:

```sh
project=$(examples/target-room/build.sh)
godot --path "$project"
```


The first click captures the pointer without firing. Press **R** while captured to reset the room.
Use **WASD** to move, move the mouse to look, and **left-click** to send a pulse. **Escape** releases the pointer; click once to capture it again without firing. Tag the amber panels to turn them blue. Try tagging the panel behind the pillar from the starting position, then step sideways and aim again. The exposed edge of a panel and the cover in front of its center belong to different collision bodies.

## What counts as a hit?

The [game](../examples/target-room/src/) queries a segment starting at the camera and pointing through the crosshair. It excludes the player body. The [world ray API](world-query.md) returns the nearest hit in the selected collision layers, including its position and surface normal. Cover participates in the same query as the panels; the game never asks which target is closest in screen space. A pulse into open space tags nothing. The camera-mounted pulse tool is visual feedback, not a second aiming origin.

Mouse capture, relative movement, character collision and ray queries are reusable engine operations. The [scene generator](../examples/target-room/configure/) owns the room layout and targets. Which hits change color, how to aim and when to count a tag are all ordinary Terrane game rules.

## Run the playtest

```sh
examples/target-room/playtest/test.sh "$project"
# On a rendering display:
examples/target-room/playtest/test.sh "$project" --capture /tmp/target-room-frames
```

The [playtest](../examples/target-room/playtest/) has two paths. Godot's headless backend cannot capture a mouse, so the default run checks the room and ensures that an uncaptured click doesn't tag anything. On a display, the capture run drives real pointer and keyboard events: first a blocked pulse, then a pulse on the same panel after clearing cover. The [world-ray fixture](../tests/rigid-physics/) checks the collision query independently of the renderer.
