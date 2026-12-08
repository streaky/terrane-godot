# Scene signals

Use `/streaky/godot` to connect a Terrane callback to an actual Godot signal on a `scene-node-2d`. These operations are for the scene thread, while Godot is running. They do not require the nodes to be attached to the tree.

- `define-string-signal; emitter, name` declares an instance signal with one Godot `String` argument. It succeeds if the declaration already has that signature, and returns `false` for a conflicting declaration, an empty or NUL-containing name, or an unavailable emitter. Names are case-sensitive.
- `connect-string-signal; emitter, name, receiver, callback` accepts a signal declared by this helper or by Godot or a script, provided it declares exactly one `String` parameter. The callback is a `function from string to none`. Success returns a `signal-subscription`; a missing or incompatible signal or an unavailable node returns `none`. Each successful call adds one independent connection.
- `emit-string-signal; emitter, name, payload` emits through Godot, not a separate Terrane event bus. Callbacks run synchronously, including when another Godot caller emits the signal. The return value is `false` if the emitter or signal is unavailable, its signature is incompatible, the payload contains NUL (which Godot strings cannot represent), or Godot rejects the emission. Emitting to a signal with no subscribers succeeds. A malformed argument from an external emitter is not delivered to Terrane.
- `disconnect-signal; subscription` removes exactly that connection. It returns `true` when removed and `false` if already disconnected or if its emitter is no longer available. This also works inside a callback: it cannot undo a call already in progress, but prevents further calls to that subscription.

Delivery is main-thread only. If a Godot caller emits from a sub-thread process group, the Terrane connection rejects the call rather than running the callback. Emit from the main thread (or defer the emission to it) when connecting a Terrane receiver.

A `signal-subscription` is a non-owning connection identifier. Copying or dropping it neither duplicates nor removes the connection. Keep a copy if you need to disconnect explicitly. Detaching and reattaching either node preserves existing connections; reconnecting is not necessary. Once the receiver is queued for deletion (including through an ancestor), its callback is skipped; destruction of either node removes the engine connection and releases its callback. Retaining the subscription or either node handle does not extend engine object or callback lifetime.

## Headless regression probe

From the package root, set `GODOT_LIBRARY` to the built shared library and run:

```sh
./examples/room/build.sh
probe=$(terrane build examples/room/tests/signals)
"$probe" "$GODOT_LIBRARY" examples/room/.trn/game
```

The probe checks native Godot emission, nested delivery, disconnection inside a callback, and cleanup when a receiver is destroyed.
