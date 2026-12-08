# A physics behavior in a Godot scene

The first supported behavior is deliberately small: update a 2D node's **local position** on a physics tick. Godot owns the scene and the clock. Game code supplies a Terrane function; it does not implement a Rust trait or write a Godot script to forward each tick.

Both entry points use the same [motion rule](../examples/motion/rules/src/motion.trn) and [generated registration](scene-authoring.md) to register `slide-right` before the scene's nodes become ready. When stock Godot loads the extension, the [extension's `main`](../examples/motion/src/main.trn) does the registration. When [Terrane hosts the engine](embedded-host.md), the executable supplies a setup callback instead: the library must not call the host's `main` again. Neither mode runs gameplay during an editor import.

In a scene, add a `TerranePhysicsNode2D` and set its `behavior` property to the registered name. The node selects its callback when it becomes ready. Each physics tick passes that node's current local position and the elapsed time in seconds; the returned position is applied to that node. Two nodes may use the same callback without sharing a position. An unknown behavior is reported and that node stops processing physics ticks.

Registration and callbacks require the active Godot scene thread. Registration from any other thread is rejected and reported without storing the callback. When entering the running scene, `TerranePhysicsNode2D` selects **Main Thread** even under a **Sub Thread** ancestor; explicitly configuring the node as **Sub Thread** logs a warning naming the class. Do not change the controller's process thread group while it is in the tree.

The game chooses what the update means. In the example it adds `30 × delta` to the horizontal coordinate and leaves the vertical coordinate alone. The polygons are ordinary scene children; the library neither draws them nor knows how fast they should move. This callback is not a general node handle, a collision-aware movement operation, or a frame-rendering callback.

To build and run the example, follow the [package instructions](../README.md#run-the-motion-example). The [hand-authored scene](../examples/motion/game/motion.tscn) shows how to bind the same behavior to two instances; either example build script accepts `--authored` to stage that scene instead of generating it.

### Loading without an editor session

The example stages the extension descriptor in the project's extension list before starting Godot. This loads the node class before the scene is parsed and avoids requiring an editor scan on a headless build server. With Godot 4.7.2 on Linux, a cold editor import that first discovered this extension mid-scan aborted during shutdown; pre-registering the same descriptor before import exited cleanly. This scene uses built-in polygons, so a normal build does not run the importer at all.
