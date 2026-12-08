# What the examples demonstrate

This is a map of public operations exercised by consumers, not a percentage of godot-rust wrapped. A camera or light authored in a `.tscn` is evidence it works in that scene, **not** that Terrane can create or configure every property of that engine type.

| Area | Evidence | Where the evidence stops |
| --- | --- | --- |
| Terrane starts Godot | The [embedded motion host](embedded-host.md) starts a pinned Linux `libgodot`, observes the active scene, requests a change, and returns after shutdown. | This is a separate host build, not how the stock-engine Signal Run bundle starts; it does not establish a general embedding ABI. |
| Godot calls Terrane | [Motion](physics-behaviors.md) has two independent physics instances. Room, Station and Panel add ready, fixed-step, input and signal callbacks. | These are registered classes and callback shapes, not arbitrary engine virtual methods. |
| Scenes and nodes | [Room](scene-instances.md) spawns two instances, detaches one, changes rooms and reattaches it by identity. [Station](spatial.md) reparents the same imported model with both world and local pose preservation. | Node2D and Node3D handles are not a general typed view of every scene object. |
| Objects, values, signals | [Signal tests](scene-signals.md) exercise payload delivery, nested emission, explicit disconnect and receiver destruction; transforms are values rather than live node references. | Only specific payload and callback signatures are exposed. Arbitrary `Variant` payloads and engine collections are not established. |
| Resources and assets | Packed scenes have releasable leases. Signal Run checks [texture and shader loads](materials.md), including missing versus wrong-type resources; Station loads a Godot-imported glTF. | This does not provide a general custom-resource loader, background streaming or a general resource cache. |
| 2D and 3D worlds | Signal Run follows a moving body with a camera; Station includes a lit 3D scene, an imported model on moving mounts, and two camera views. | Tile editing, procedural geometry, skeletons, and runtime construction of cameras/lights are not demonstrated. |
| Rendering and shaders | Signal Run changes one material's shader float and observes the affected and unaffected sprites in the same frame. A [private station monitor material](viewport.md) samples a second viewport. | Not a general material parameter system or rendering-device API. Terrane shader authoring remains a separate research question. |
| Animation and audio | The [scanner](animation.md) distinguishes replacement from natural finish. A [positional chime](audio.md) plays on SFX while music continues on its own bus; the test inspects actual mixed samples. | No demonstrated blending, skeleton animation, general mix graph editing or 3D audio API. |
| Input and UI | [Signal Run](game-ui.md) uses named movement and raw key events, native focus, pause and button activation. A confirm consumed by Resume does not transmit underneath. | Controls/layouts are largely scene-authored. Gamepad, pointer and rebinding workflows need separate proofs. |
| Physics and navigation | [Player movement](player-physics.md) hits a real wall and detects a pickup overlap. [Station navigation](navigation.md) follows a mesh path and stops at a partial endpoint without reporting arrival. | Not general ray/shape queries, arbitrary collision data, avoidance, or a 3D character controller. |
| Timing and game state | Signal Run pauses movement and the room timer but not its overlay. Score survives a scene change; the old room's timer/labels do not; replay begins fresh. | The game owns state. No general state manager, deterministic engine replay, or network synchronization is implied. |
| Editor and build-time authoring | [Panel](editor-behaviors.md) places the same behavior twice, persists different Inspector values and signal connections, and plays the reopened scene. [Motion](scene-authoring.md) also generates saved nodes and bindings deterministically. | Panel uses one registered `Node2D` class with a string setting and string result. There is no arbitrary Inspector schema, hot rebuild or general `.tscn` serializer. |
| Building and testing | [Signal Run shipping](shipping.md) separates the player bundle from the developer playtest. Engine-free rules, a headless playthrough, rendered viewport captures and mixer probes answer different questions. | The distribution target is compatible Linux x86-64 machines, not a standalone binary for every Linux distribution or an export pipeline for other platforms. |

## Remaining native boundaries

- `godot_bridge`, `embedded_host` and `editor_behaviors`: stock extension entry, embedded engine ABI, class metadata, exported properties and callback dispatch. An editor-loadable class is not the same as starting game code in the editor.
- `scene_runtime`, `scene_signals`, `spatial`: scene-thread checks, resource leases and detached-node custody, queued/stale ID checks, scoped borrows and reentrant signal dispatch. Pose/visibility operations already use projections where practical; these modules are not an alternative game object model.
- `playable_physics`, `playable_ui`: engine virtual methods, input dispatch, native controls, timers, collision and overlap operations. Game-specific key choices, scoring and pause policy stay in Terrane.
- `materials`, `animation`, `audio`, `viewport`, `navigation`: typed resource loading/duplication, clip completion, playback and engine calls unavailable in the minimal projected class set. A `try_call` used inside one of these modules is not public coverage of everything callable on that engine object.
- The separate [playtest package](../playtest/) bridges real engine frame notifications, input, scene inspection and viewport readback. Godot loads it alongside the game only for a test; it is not linked into the game. The shader-pixel and PCM probes still use GDScript for direct render/audio inspection.

## Suggested next work, in order

1. **Widen typed engine access from an existing handle.** Start with one operation currently confined to a bridge (for example, inspecting a collision normal or changing a non-float material parameter). Try projection first; retain stale-handle and thread checks. Prove the caller can perform the operation on a node obtained from an ordinary scene helper.
2. **Make editor behavior schemas richer.** Try a second property type and a non-string signal payload. Save two configured instances, reopen them, and verify delivery and diagnostics without introducing a per-game Rust class.
3. **Extend a real 3D consumer.** Drive a clip on an imported character or steer a physics body along Station's partial path. Use it to decide which animation, physics and resource operations deserve public APIs rather than wrapping classes by count.

Treat wider platform distribution and GPU shader authoring as separate decisions; neither follows from shipping one Linux game.
