# Midnight Relay: courier handoff

![The two couriers meet at the transfer mark and pass the glowing lantern between their hands.](../examples/courier/screenshots/handoff.png)

From the `terrane-godot` package root:

```sh
project=$(examples/courier/build.sh)
godot --path "$project"
```

Use **WASD** or the **arrow keys** to follow the painted route around the obstruction to the diamond. Press **Space** to offer the lantern. Stay close until the hands meet, or back away during the reach to keep it. **R** resets the encounter. Try walking into the obstruction: the character stops striding even while the movement key stays down.

After a pause or loss of keyboard focus, press a movement key again to start walking. Backing away during a reach leaves the receiver free to finish the gesture; **R** resets both couriers, so you can start the encounter again without waiting for that gesture to finish.

## What the demo exercises

The [asset generator](../examples/courier/generate-courier.py) creates the original mesh, skin and animation tracks in one self-contained glTF; run it with Python to regenerate the artwork. The imported `idle` and `walk` clips loop, while `reach` plays once. No animation data is baked into the game logic.

The two couriers are instances of [one imported skinned character](../examples/courier/assets/courier.gltf). They share the artwork and clips, not the current pose. The [scene generator](../examples/courier/configure/) defines the platform, characters and animation graph. On each fixed step the [game](../examples/courier/src/) calls [`move-character-and-slide-3d`](player-physics.md) and blends idle and walk from the displacement it returns, not the velocity the player requested. A reach is a temporary animation, not another movement mode.

The lantern is one live scene node. While a hand moves, its attachment follows the posed bone even if the courier's feet stay put. Changing which hand carries it is a scene operation. Deciding *when* a handoff counts, how close to stand, or whether stepping away cancels it belongs to the game. The reusable [animation API](animation.md) has no concept of couriers or inventory.

## Run the playtest

```sh
examples/courier/playtest/test.sh "$project"
# On a rendering display:
examples/courier/playtest/test.sh "$project" --capture /tmp/courier-frames
```

The [Terrane playtest](../examples/courier/playtest/) drives the player controls and observes the actors and prop in the running scene. Its headless measurements and rendered frames answer different questions: a transform can be right while an imported mesh, attachment offset or camera still looks wrong.
