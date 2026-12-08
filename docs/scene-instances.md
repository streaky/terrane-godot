# Scene instances

Use `current-room` inside the scene-changed callback passed to `run-embedded`. It looks up Godot's current scene at the time of the call rather than reusing the callback's scene path. A path identifies the saved resource; a `scene-node-2d` identifies one live object, even when two objects came from that same resource.

```terrane
from /streaky/godot import current-room, load-packed-scene, instantiate-scene, construct-node-2d, physics-position-2d, scene-error

function populate-room throws scene-error;
    room = current-room;
    if room != none
        collectible = load-packed-scene; 'res://collectible.tscn'
        left = instantiate-scene; collectible, room
        right = instantiate-scene; collectible, room
        collectible.release;
        left.set-local-position; (instance physics-position-2d; -24.0, 0.0)
        right.set-local-position; (instance physics-position-2d; 24.0, 0.0)
        label = construct-node-2d; room, 'Marker'
        print; (label.name;)
```

- `current-room` returns `none` if there is no active room. A room or packed scene with a non-`Node2D` root is a `scene-error`.
- `load-packed-scene` loads a Godot resource such as `res://collectible.tscn`. `instantiate-scene` makes a new copy and attaches its root under the given parent. `construct-node-2d` creates and attaches an empty `Node2D`. Both return the same handle type as `current-room` and `child`.
- Call `packed.release;` when you no longer need to instantiate it. Each successful load makes a separate lease; copies of that lease stop working when any copy releases it. Releasing a resource does not remove its already spawned instances. Scene teardown releases any outstanding resource leases.
- `node.child; 'Group/Marker'` looks up a relative descendant. Use nonempty child names separated by `/`, not absolute paths, `.` or `..`, `%Name` shortcuts, or property subpaths. The same descendant-path rules apply to 3D children and to APIs that locate a descendant by path. `child` returns `none` for a missing or queued-for-deletion node; a live node of the wrong type raises `scene-error`. `node.name;` returns the actual Godot name, which Godot may adjust to avoid sibling name collisions. `local-position` and `set-local-position` read or write the transform relative to the parent, not world coordinates. A returned position is a value, not a live view into the transform.
- `node.detach;` removes the node from its parent without freeing it. `node.attach; parent` attaches a parentless node and keeps the same identity and local transform. The package retains custody of detached roots until reattachment, deletion, or scene teardown. A detached root can outlive a room change. Detach first if the node already has a parent; attaching it to itself or a descendant is an error.
- `node.queue-free;` requests deletion at the end of the frame. The node and its descendants are treated as stale immediately. The parent, other children, and other instances of the same scene remain live. Dropping a handle alone does not remove a node.

`node.identity;` is an opaque integer you may compare even after a node is stale. Copying a handle does not copy the node or keep it alive. `node.is-live;` returns `false` for a stale handle or outside the active scene thread. All other operations require the active scene thread; they raise `scene-error` when given a stale handle. Do not perform scene operations from Terrane worker tasks.
