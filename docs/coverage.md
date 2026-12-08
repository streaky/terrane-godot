# What the examples demonstrate

[Signal Run](../examples/round/), [Survey Station](../examples/station/) and the [Suspension Playground](../examples/suspension/) are playable consumers. This table distinguishes what they exercise from narrower [regression fixtures](../tests/) and from features the library does not yet provide. A camera or light authored in a `.tscn` shows it works in that scene, not that Terrane can configure every property of that engine type.

| Area | Evidence | Where the evidence stops |
| --- | --- | --- |
| Terrane starts Godot | Signal Run's [host](../examples/round/host/) starts the same game used by the stock extension, observes its scenes and returns after shutdown. The [Motion fixture](embedded-host.md) isolates host paths and launch failures. | The embedded runtime is a separate build, not a general embedding ABI or part of the Linux player bundle. |
| Godot calls Terrane | Signal Run handles ready, input, fixed ticks, timers and signals. Station responds to console activation and advances the carrier and rover in physics time. | These are registered classes and callback shapes, not arbitrary engine virtual methods. |
| Scenes and nodes | Signal Run carries the same live relay through pickup and delivery; [Station](spatial.md) reparents the imported model while preserving world or local pose. The [scene view fixture](../tests/scene-views/) binds named buttons and spatial nodes against generated and editor-authored trees. | A view checks declared members at bind time; it does not type every node in a scene or generate a new Godot method surface. The [Room fixture](scene-instances.md) covers detached custody separately. |
| Objects, values, signals | [Signal tests](scene-signals.md) exercise payload delivery, nested emission, explicit disconnect and receiver destruction; transforms are values rather than live node references. | Only specific payload and callback signatures are exposed. Arbitrary `Variant` payloads and engine collections are not established. |
| Resources and assets | Packed scenes have releasable leases. Signal Run checks [texture and shader loads](materials.md), including missing versus wrong-type resources; Station loads a Godot-imported glTF. | This does not provide a general custom-resource loader, background streaming or a general resource cache. |
| 2D and 3D worlds | Signal Run follows a moving body with a camera; Station includes a lit 3D scene, an imported model on moving mounts, and two camera views. | Tile editing, procedural geometry, skeletons, and runtime construction of cameras/lights are not demonstrated. |
| Rendering and shaders | Signal Run changes one material's shader float and observes the affected and unaffected sprites in the same frame. A [private station monitor material](viewport.md) samples a second viewport. | Not a general material parameter system or rendering-device API. Terrane shader authoring remains a separate research question. |
| Animation and audio | The [scanner](animation.md) distinguishes replacement from natural finish. A [positional chime](audio.md) plays on SFX while music continues on its own bus; the test inspects actual mixed samples. | No demonstrated blending, skeleton animation, general mix graph editing or 3D audio API. |
| Input and UI | [Signal Run](game-ui.md) uses named movement and raw key events, native focus, pause and button activation. A confirm consumed by Resume does not transmit underneath. | Controls/layouts are largely scene-authored. Gamepad, pointer and rebinding workflows need separate proofs. |
| Physics and navigation | [Player movement](player-physics.md) hits a wall and detects a pickup. [Station navigation](navigation.md) stops at a partial endpoint without reporting arrival. The [suspension rig](suspension.md) computes spring and damping forces in Terrane, using contact rays and point velocities to drive a real rigid body. | The rig uses Godot's integrator. It is not a Terrane collision solver, general shape-query interface or vehicle controller. |
| Timing and game state | Signal Run pauses movement and the room timer but not its overlay. Score survives a scene change; the old room's timer/labels do not; replay begins fresh. | The game owns state. No general state manager, deterministic engine replay, or network synchronization is implied. |
| Editor and build-time authoring | The examples generate their scenes, text resources, project configuration and extension descriptors. The [reference comparison](../tests/game-authoring/) also checks every such file in the Signal Run and Station stock stages against independent fixtures. The [editor fixture](editor-behaviors.md) separately checks save/reopen behavior. | The structural writer supplies Godot syntax, not a typed schema for every Godot property. Game classes and imported resources still need to exist when Godot loads the generated files. |
| Building and testing | Each game has a separate Terrane playtest. Suspension also tests its force law without Godot. [Signal Run shipping](shipping.md) exercises engine-free rules, rendered captures, real mixer samples, and a relocatable player bundle. | Shipping is demonstrated for Signal Run on compatible Linux x86-64 machines, not for every engine/platform pair. |

## Remaining native boundaries

- `godot_bridge`, `embedded_host` and `editor_behaviors`: stock extension entry, embedded engine ABI, class metadata, exported properties and callback dispatch. An editor-loadable class is not the same as starting game code in the editor.
- `scene_runtime`, `scene_signals`, `spatial`: scene-thread checks, resource leases and detached-node custody, queued/stale ID checks, scoped borrows and reentrant signal dispatch. Pose/visibility operations already use projections where practical; these modules are not an alternative game object model.
- `playable_physics`, `playable_ui`: engine virtual methods, input dispatch, native controls, timers, collision and overlap operations. Game-specific key choices, scoring and pause policy stay in Terrane.
- `materials`, `animation`, `audio`, `viewport`, `navigation`: checked handles, resource ownership and engine calls outside the selected bindings. The bridges expose only their documented operations, not every method callable by name on those engine objects.
- The separate [playtest package](../playtest/) bridges real engine frame notifications, input, scene inspection and viewport readback. Godot loads it alongside the game only for a test; it is not linked into the game. The shader-pixel and PCM probes still use GDScript for direct render/audio inspection.

### Why the package uses minimal bindings

The library and playtest pin `godot` 0.5.5 with `api-4-7` and `default-features = false`. The crate's default `__codegen-full` feature adds classes such as `AnimationPlayer`, `AudioStreamPlayer2D`, `ShaderMaterial`, `Area2D`, and `Control`. Their absence in this package is a build-cost choice, not a claim that Terrane cannot project those classes.

The original comparison built the Signal Run extension with `terrane build .` in two disposable source copies, changing only the Godot library's `default-features` setting. It used Linux x86-64, Terrane `9500cff3`, the round package's pinned toolchain and debug profile, `CARGO_BUILD_JOBS=4`, the same populated Cargo registry, and fresh, separate `.trn` build and projection caches. The warm retry reused the completed minimal build without changing any inputs. To repeat it with the current game, include its local runtime and rules packages.

| Binding set | Cached `godot-core` rustdoc JSON | Cold dependency projection | Cold extension build (total) | Warm unchanged build |
| --- | ---: | ---: | ---: | ---: |
| Minimal | 27.7 MiB | 48.75 s | 64.52 s (14.86 s compiling the native artifact) | 0.09 s |
| Full | 165.5 MiB | Still reconciling projected owners and dependencies at 150 s; rustdoc generation had finished | Stopped at the 150 s timeout before native compilation | Not measured |

The JSON sizes compare the same cached rustdoc input to projection, not the final extension or total cache size. Full codegen made that input about six times larger. The test-only playtest extension was not built in this comparison.

Keep minimal bindings for now: full codegen spent longer in projection alone than the minimal extension took end to end. This is a bounded build-cost result, not a compilation error, a warm-cache comparison, or evidence that full bindings are unprojectable. Terrane's separate full-codegen survey covers generated API discovery, not the cost or method coverage of this game extension. Revisit the feature choice when the same cold build completes within a comparable budget, or when a narrower generated set exposes the needed methods at similar cost. Prove a typed call in a real consumer before replacing its dynamic dispatch.

### When to remove the remaining adapters

Remove the typed-call and lifecycle parts independently. Adding an engine class to the generated set makes typed calls possible to investigate; it does not supply safe instance lookup, host virtuals, or receiver-linked callbacks.

See the native boundaries for [extension registration](physics-behaviors.md), [embedding](embedded-host.md), [scene instances](scene-instances.md), [scene signals](scene-signals.md), [spatial operations](spatial.md), and [editor behaviors](editor-behaviors.md). The four [inline signal calls](../src/signals.trn) each state which operation must become expressible before its adapter can go.

| Bridge | Remove the native code when |
| --- | --- |
| `animation` | Terrane can resolve a live `AnimationPlayer` from the owner, control playback through projected methods, and keep a receiver-linked finish observer. The scanner must still report exactly one deferred outcome for completion, replacement or stop, and none after teardown. |
| `audio` | Terrane can resolve and revalidate the player, load and downcast an `AudioStream` with the same failure distinctions, and assign and start it through typed calls. A failed load must leave the old stream in place; a successful dispatch must leave playback ownership with Godot. |
| `materials` | Terrane can load and cast resources, revalidate the node for assignment, and shallow-duplicate a `ShaderMaterial` to write a float parameter. The external materials fixture must still distinguish missing from wrong-type resources without changing assignments on failure, and the private write must not affect the other sprite. |
| `navigation` | Terrane can resolve a live owner's `World3D`, query the typed `NavigationServer3D` with the map RID, and read packed points without an extra bulk copy. Preserve `waiting-for-map` versus `no-route`, and use the Station probe to check that a partial endpoint is not reported as arrival. |
| `viewport` | Terrane can resolve the mesh and `SubViewport`, obtain the live viewport texture, shallow-copy a typed surface material, and install the albedo texture on that surface alone. The monitor probe must still see the live feed on the receiving surface without changing its shared material or mesh. |
| `playable_physics` | Terrane can declare per-instance fixed-step and input hooks with scene-thread delivery and teardown, and project the mapped input, body motion, collider and overlap calls on checked handles. Signal Run must still block on the wall, detect the pickup overlap, and not start movement from a consumed GUI event. |
| `playable_ui` | Terrane can declare the ready and ordered input virtuals, resolve the controls, bind receiver-linked button and timer signals, and call the typed focus, timer, and scene APIs. The round playtest must still show that focus confirmation reaches the button but not gameplay, and callbacks from the old scene must not survive its destruction. |
| `playtest_bridge` | A Terrane test extension can declare its own entrypoint, attach process/physics/post-draw callbacks with teardown, and project real key injection, checked observations and viewport readback. The separate driver must still advance while the game is paused, play an unchanged round, and capture only a rendered frame. |

## Suggested next work, in order

1. **Widen typed engine access from an existing handle.** Start with one operation currently confined to a bridge (for example, inspecting a collision normal or changing a non-float material parameter). Try projection first; retain stale-handle and thread checks. Prove the caller can perform the operation on a node obtained from an ordinary scene helper.
2. **Make editor behavior schemas richer.** Try a second property type and a non-string signal payload. Save two configured instances, reopen them, and verify delivery and diagnostics without introducing a per-game Rust class.
3. **Extend a real 3D consumer.** Drive a clip on an imported character or steer a physics body along Station's partial path. Use it to decide which animation, physics and resource operations deserve public APIs rather than wrapping classes by count.

Treat wider platform distribution and GPU shader authoring as separate decisions; neither follows from shipping one Linux game.
