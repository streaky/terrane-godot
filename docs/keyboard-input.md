# Scene-owned keyboard bindings

Use `scene-key-bindings` when a scene has a set of named key actions. Build the bindings when setting up the scene and call `connect` with the owning node's identity. Each listener takes its own snapshot of the bindings, follows its owner's process mode, and is freed with that node. There is no process-wide registry. `connect` returns `false` if it cannot attach the listener.

```terrane
from /streaky/godot import key-w, scene-key-bindings, scene-node-3d

private class movement
    forward bool = false

private function bind-movement bool; root scene-node-3d, state shared ref movement
    keys = instance scene-key-bindings;
    forward = function bool; pressed bool, echo bool
        if echo
            return false
        state.forward = pressed
        return true
    interrupted = function;
        state.forward = false
    keys.bind; (key-w;), forward
    return keys.connect; (root.identity;), on-interrupted = interrupted, physical = true
```

- `bind` associates one callback with a key code. Binding the same key again replaces that callback. Named helpers include `key-a`, `key-d`, `key-r`, `key-s`, `key-w`, `key-z`, and `key-escape`.
- Use logical codes (the default) for shortcuts labeled by character, or `physical = true` for layout-independent positions. This setting selects the code space for every binding and the fallback on that listener. For example, the key at QWERTY **W** can have logical code **Z** on an AZERTY keyboard and still match `key-w` in physical mode.
- A bound callback runs synchronously and receives `pressed` and `echo` unchanged. Returning `true` consumes the event before GUI and unhandled input; returning `false` leaves it available. The optional `fallback` receives `(code, pressed, echo)` **only for unbound keys**, and its return value works the same way. Without a fallback, unbound keys pass through.
- For held actions, supply `on-interrupted` to clear held state on focus loss, pause, or disable. An echoed press can arrive without another fresh press, so ignore echoes if repeating must not re-arm the action.

Use `connect-raw-key` or `connect-raw-key-3d` for a single raw callback without bindings, or `connect-unhandled-key` on a 2D owner to listen after GUI input instead.

In a Godot playtest, `key` sends matching logical and physical codes. Use `key-with-codes` with distinct codes to test remapped keyboard layouts, and pass `echo = true` to inject a repeat.
