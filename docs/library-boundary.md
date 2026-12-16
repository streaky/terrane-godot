# What belongs in `streaky/godot`?

`streaky/godot` is a library for people writing games. Its test game is an ordinary consumer: it should be possible to remove the game and still build and use the library. This is a design boundary, not a list of APIs available today.

## Decide by what another game would need

If another game would need the same engine operation but make a different gameplay decision, put the operation in the library and leave the decision to the caller. Don't wait for a second game to extract an obviously reusable operation. Equally, sharing a convention across a few games doesn't make it an engine concern: a studio's preferred inventory system or menu flow can live in a separate library built on this one.

| Library responsibility | Consumer responsibility |
| --- | --- |
| Start the engine with a supplied project; report a scene-load failure; return the loaded scene instance. | Choose the project, the next scene, and what the player sees if it cannot load. |
| Register Terrane behavior, deliver per-instance callbacks, and disconnect signals safely. | Decide what happens when a player enters a pickup area and how much the pickup is worth. |
| Load a material, isolate an instance's parameters, and change a shader value. | Supply the shader and art, choose the flash color, and decide when a hit triggers it. |
| Expose input actions, focus, and event consumption. | Choose the bindings, design the dialog, and decide what confirming it means. |

The public surface includes conveniences as well as low-level engine access. For example, a scene-loading helper should return a scene the caller can inspect and modify. A game should not have to reimplement the loader just to reach a child node.

## Keep the implementation in Terrane

Choose the classes, functions and ownership you would want if every engine operation were projected. Keep validation, ordering, error handling and the decision to reacquire a target in those Terrane operations. Use a projected call where possible and an inline `rust` expression for a missing operation. A new projection should usually replace that expression without changing the calling code.

Keep a separate Rust module where the lifetime or ABI really demands it: class registration and virtual methods, engine-owned callbacks, scoped native buffers, and guards that must survive reentrant engine calls or unwind. Don't expose an unchecked engine handle to save a lookup, split an atomic update, or copy a per-frame buffer to shorten an inline block. See [remaining native boundaries](coverage.md#remaining-native-boundaries).

## Keep the consumer honest

The game depends on the public package. The package does not import the game's types, load its assets by convention, or require its project settings to build. If the test game needs private package internals or a local Rust shim for a generally useful engine operation, treat that as a library gap. Implement and document the operation in the package rather than shipping a workaround as example code.

Test the reusable contract with neutral inputs: load a caller-supplied scene, release one instance, and observe that another still receives signals. Use the game to test the composition: collecting an item updates the score and opens the exit. A passing round is valuable integration evidence, but it doesn't tell another author what happens to a callback when its receiver is freed.
