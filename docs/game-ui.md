# Playable scenes: input, controls, and timers

Import these operations from `/streaky/godot`. They operate on the active Godot scene thread. The game chooses the action bindings, focus order, pause rules, timer settings, and destination scenes.

## Wire a scene when it becomes ready

Use `TerraneUiNode2D` wherever a saved scene needs a Terrane ready callback. Set its exported `behavior` to the name passed to `register-scene-ready; name, callback` in the consumer's `main`. The callback receives a `scene-node-2d` for that instance after its children are ready. Register a name only once; it can be bound by multiple independent scene instances. Empty and duplicate names are rejected, and an unregistered behavior reports a Godot error when the node becomes ready. The registration is cleared at engine scene teardown.

Control and timer paths are relative descendant names, for example `Menu/Continue`. Pass the node that should own the connection as `owner`; it does not have to be the scene root.

## Keyboard input and GUI focus

For per-key handlers shared by a scene's gameplay objects, see [routing keyboard input](keyboard-input.md). Use the raw callbacks below when you want to inspect every event directly.

- `connect-raw-key; owner, callback` receives keyboard events during Godot's `_input`, **before** GUI handling. Use this for events that must be considered even when a control has focus.
- Pass an optional third argument, `on-interrupted`, to `connect-raw-key` if you track held keys. Godot calls this no-argument callback when the listener pauses or is disabled, or when the window or application loses focus. Clear your held-key state there rather than waiting for releases that may never arrive. A single focus change may cause more than one notification.
- `connect-unhandled-key; owner, callback` receives events during `_unhandled_input`, **after** the GUI and shortcut handlers. Use this for gameplay keys so a focused control can accept the event first.
- Both callbacks take `(keycode, pressed, echo)`: Godot's logical key code, whether the key is pressed, and whether this is an auto-repeat event. Return `true` to mark the current viewport event handled; return `false` to leave propagation alone. These are dispatch callbacks, not global input polling; event consumption does not change the engine's global key state. The listener inherits its owner's process mode and leaves the tree with it.
- `connect-raw-key-3d; owner, callback, on-interrupted, physical` provides the same raw dispatch for `scene-node-3d`. Pass `true` as the optional fourth argument to receive Godot's physical key code instead, for bindings that track key positions across keyboard layouts. Keep using logical codes for layout-sensitive bindings.
- `connect-button-pressed; owner, path, callback` connects a no-argument callback to the real `BaseButton.pressed` signal. A focused, enabled button receives its normal Godot `ui_accept` keyboard or joypad-button event before the library stops that event from reaching unhandled gameplay input. Joypad axes bypass the shortcut stage, so do not bind the same axis to both confirmation and gameplay if you need that guarantee. Other keys and programmatic signal emissions are not consumed by the connection. `focus-control` and `release-control-focus` invoke Godot focus methods on a `Control`. Configure focusability in the saved scene; a successful method call does not make an ineligible control focusable.
- `set-control-visible; owner, path, visible` changes a control's visibility. `set-text; owner, path, text` updates a control that exposes `set_text`, such as `Label` or `Button`.

A [named scene view](scene-authoring.md#named-scene-views) exposes `scene-button` for a `Button` or one of its subclasses. For a `TextureButton` or `LinkButton`, use `connect-button-pressed` instead: those are `BaseButton` nodes, not `Button` nodes. `scene-button.connect-pressed` uses the same `pressed` signal and the same `ui_accept` handling as the path-based connection, including the joypad-axis caveat. It follows the bound button's identity, not its original path.

`scene-button.focus` throws `scene-error` if the button does not take focus. A detached, hidden, or non-focusable button is not eligible. Reparenting a live button does not require rebinding it: after attaching it to a visible, focusable location, use the same handle. `scene-button.set-visible` changes visibility without changing identity.

## Capture the pointer and read relative motion

Call `connect-pointer; owner-id, motion, primary, on-interrupted` with a scene node's `.identity;`. It returns `scene-pointer` or `none` if it cannot attach a listener. The listener is a child of that owner and inherits its process mode.

- Use `pointer.capture;` to request Godot's captured mouse mode. It returns `false` if the owner is not processing in a focused window, another listener owns capture, Godot is already in captured mode with no Terrane owner, or Godot does not enter captured mode. If this listener already owns capture, the request leaves captured mode unchanged or re-enters it after an external mode change. Either way, the original mode saved for release is kept. `pointer.captured;` checks both ownership and the engine's current mouse mode.
- `motion` takes `(dx, dy)` in unscaled screen pixels and runs only during capture. `primary` takes `(pressed)` and receives the left button's press and release, including while uncaptured. Both run before GUI handling in the focused window; return `true` to consume the event, or `false` to let Godot continue propagation. A different listener does not receive pointer input while this listener owns capture. An uncaptured click does not capture automatically; the game decides when to capture and whether that click should reach the GUI.
- `pointer.release;` gives up this listener's capture and restores the previous mouse mode if the mouse is still captured; it returns `false` if the listener does not own capture. If other code changed the mouse mode away from captured, releasing leaves that mode alone. Clear your held state when explicitly releasing. If focus is lost, or Godot pauses or disables the listener, the library releases any capture and calls `on-interrupted`. Clear held buttons, movement keys, and unconsumed motion there instead of waiting for releases that may never arrive. One focus change may generate more than one notification. Pointer capture is also released when the listener leaves the tree, without calling game code during teardown.
- Godot's headless display backend does not enter captured mouse mode. Uncaptured primary input can still reach the listener, but capture-dependent input needs a display backend that supports capture.

The [Light Relay playtest](target-room.md) checks that uncaptured primary input does not fire in a headless run. Its display run also checks external capture ownership, restoration of the earlier mouse mode, interruption cleanup on focus loss and pause, and Escape/Resume without firing.

## Read and write bound control text

Use `bind-view-line-edit; root-id, path` to read a `LineEdit` from a 2D or 3D scene. Pass the scene root's `.identity;` and the relative descendant path. `scene-text-control.text` returns the current contents, including an empty string; it does not submit the field or change its focus. Validate and apply the value in the game. Use `bind-view-label` for a `Label`; `scene-text-control.set-text` updates either bound control, and `scene-button.set-text` changes the caption of a bound `Button`.

On a bound `LineEdit`, `set-placeholder` changes the hint shown when the field is empty. It does not change the editable text. Calling it on a `Label` throws `scene-error`.

Bindings throw `scene-error` for missing paths or nodes of the wrong class. Bound controls are non-owning: they follow the original node through reparenting, not a replacement at the old path. Calls throw `scene-error` off the active scene thread, after the target or an ancestor is queued for deletion, or when the engine rejects the call. Text setters reject embedded NUL characters.

## Pause, timers, and scene changes

- `set-paused; owner, paused` sets the owner's `SceneTree` pause state. Author process modes on the nodes that should keep processing when paused or stop independently of their parent. Signals themselves are not disabled by pausing.
- `connect-timer-timeout; owner, path, callback` connects a no-argument callback to a descendant `Timer` in the scene. Set wait time, `autostart`, `one_shot`, and process mode on that Timer as appropriate. An autostart Timer uses engine time and pause rules; this connection does not start or reset it.
- `start-timer; owner, path` starts or restarts a descendant `Timer` using its configured wait time. Use a scene-owned one-shot timer to end a temporary effect without leaving a callback running after the scene changes.
- `change-scene-to-file; owner, path` requests Godot's scene change to a project resource path such as `res://next.tscn`. A successful request removes the old scene from the tree before Godot installs the new one at the end of the frame; do not use the old scene for more work after requesting the change. Pause is a property of the tree, not the outgoing scene; the game decides whether to clear it.

The path-based operations return `false` if the owner or target is unavailable, the target has the wrong type, or the engine rejects the requested operation. Each successful connection adds one callback. The button and timer callbacks are synchronous; detaching the owning node suspends delivery and destroying either the owner or emitter removes the connection. Destroying an input owner releases the listener and its captures. A scene change does not carry these subscriptions or Timer nodes into the next scene; store data that needs to survive in consumer-owned state.

## Show a spatial scene's UI layer or quit

Pass the `.identity;` of a live `scene-node-3d` to either operation.

- `set-spatial-layer-visible; root-id, path, visible` shows or hides a `CanvasLayer`, for example a HUD at `Overlay/HUD`. The path must name a descendant of the supplied node, which can be detached from the scene tree. It throws `scene-error` for an invalid path, a missing or queued-for-deletion target, or a target that is not a `CanvasLayer` (even if it has its own visibility property).
- `quit-spatial-scene; root-id` requests shutdown of the entire Godot application with the default success exit code. It does not just unload the scene. Finish any game cleanup before requesting shutdown. A detached node has no scene tree and causes `scene-error`.

Both operations throw `scene-error` if the ID does not identify a live `Node3D` or the call is made off the active scene thread.

## Native boundary

`rust/playable_ui.rs` registers the lifecycle and input virtuals, resolves checked instance IDs and descendants, and marks the current input in its viewport. The minimal Godot bindings do not include `InputEventKey`, `InputEventMouseMotion`, `InputEventMouseButton`, `Control`, `BaseButton`, `LineEdit`, `Label`, or `Timer`; the bridge checks the engine class before calling class-specific methods or connecting built-in signals. Pointer capture uses Godot's mouse mode; only its owning listener can restore the previous mode. Geometry-independent visibility and tree pause use projected calls on checked engine bases. Scene change uses native path conversion and the `Error` result. The shared receiver-linked callable in `rust/scene_signals.rs` handles reentrant delivery and engine-owned cleanup for both button and timer connections. No game policy or action names are registered by either bridge.

Layer visibility also needs the native bridge because the minimal bindings omit `CanvasLayer`. It can move to Terrane when checked descendant lookup and a typed `CanvasLayer` downcast and visibility setter are available. The inline quit bridge checks a live `Node3D` is attached before retrieving its tree; remove it when Terrane can resolve the instance on the scene thread, check attachment, obtain the tree, and call `quit` through projected operations.
