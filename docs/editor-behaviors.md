# Wire a Terrane behavior in the Godot editor

`TerraneBehavior2D` is a `Node2D` you can place in a scene. It gives the scene author two Inspector properties, an `activate()` method, and an `activated(result: String)` signal. The game supplies a Terrane function; neither the behavior nor the scene wiring needs a Rust type or a GDScript adapter.

## Register a behavior

Depend on `streaky/godot` and register a function from `string` to `string` in your Godot dynamic library's Terrane `main`:

```terrane
namespace behavior-example

from /streaky/godot import register-editor-behavior

function describe string; value string
    return 'Selected: ' + value

function main;
    if not (register-editor-behavior; 'describe', describe)
        print; 'Could not register describe'
```

Choose a key unique to your game. Check the return value when composing registrations: `false` means the key was empty, contained a NUL character, was already registered, or the call was not on the active scene thread. A duplicate keeps the first callback. Register before the scene runs. An [embedded host](embedded-host.md) can register from its setup callback instead.

To try this with the [Signal Panel example](../examples/panel/), run from the package root:

```sh
project=$(examples/panel/build.sh)
godot --editor --path "$project"
```

The script builds the Terrane dynamic library and installs it in the example's editable project. In your own project, use a [`.gdextension` descriptor](../examples/panel/game/panel.gdextension) with the entry symbol `terrane_godot_init` and the path to your library. Close the editor before replacing the extension, then reopen the project. The editor shows the class and its properties without running your Terrane `main` or calling the game callback.

## Place and connect two instances

The panel already binds `panel.arm` to two channels with values **Aurora** and **Beacon**. To reproduce the wiring in a new scene using the `describe` callback above:

1. Add a `TerraneBehavior2D` to the scene. Set **Behavior** to `describe` and **Value** to `First value`. Add a second instance with the same **Behavior** and **Value** set to `Second value`.
2. Add a `Button` and a `Label` for each instance. In the **Signals** dock, connect the first button's `pressed()` to the first behavior's existing `activate` method. Connect the behavior's `activated(result)` to its label's existing `set_text` method. Use the connection dialog's **Advanced** mode to select existing methods on nodes without scripts. Repeat for the second set of nodes.
3. Save, close, and reopen the scene. Confirm each behavior retains its own value and the connections are present. Run the scene and press each button: the labels display `Selected: First value` and `Selected: Second value`, respectively.

During editor authoring and when the scene first loads, the node does not call the callback. Once the node is ready in the running scene, `activate()` looks up its current **Behavior**, passes its current **Value** to the callback, and emits `activated` synchronously with the returned text. Misspelled or missing keys produce an error naming `TerraneBehavior2D` and the key, without emitting a result. Return text without NUL characters, which Godot strings cannot represent. Changing a key in Terrane requires updating any scene instances that use the old name.

Call `activate()` on the main scene thread. Calls from a sub-thread process group do not dispatch the Terrane callback.

## Why there is a native bridge

Godot needs class registration metadata to add the node from the editor, serialize its properties and connections, and expose its method and typed signal. Terrane cannot yet generate that metadata or the source callback dispatch from a declared Godot method. The package registers a single native class for every game, clears its callback registry at scene-stage teardown, and releases node and registry borrows before calling the callback or delivering its result so a receiver can safely re-enter the node. The bridge can be removed when Terrane can generate that registration and dispatch; keys, values, and game rules belong to the consumer.
