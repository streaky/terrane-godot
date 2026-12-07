# Textures and shader materials

Author textures, shaders, and materials in the Godot project. A saved scene can share the same texture and `ShaderMaterial` between sprites. Use a runtime load when the asset path is chosen by the program:

```terrane
from /streaky/godot import try-load-sprite-texture

failure = try-load-sprite-texture; sprite, 'res://art/sign.tres'
if failure != none
    print; failure.message
```

`try-load-sprite-texture` accepts a `Texture2D` (including subclasses) and assigns it to a `Sprite2D`. `try-load-canvas-shader-material` accepts a `ShaderMaterial` and assigns it to the `CanvasItem` named by a `scene-node-2d` handle. Both use Godot's loader and cache, including its import and packed-project support. A successful assignment retains the resource through the Godot node; no separate lease or release is needed.

On success, the function returns `none`. On failure, the assigned texture or material is unchanged and the function returns a `resource-error`. Inspect `kind` rather than parsing `message`:

- `missing`: Godot's loader does not recognize a resource at the path.
- `wrong-type`: the resource loaded, but is not of the required class; `actual-class` identifies the loaded class.
- `load-failed`: the loader recognized the path but could not load its resource.
- `invalid-path`, `invalid-target`, `scene-unavailable`: the path is empty or contains NUL, the target is not a live node of the required class, or the call is outside the active scene thread, respectively.

Every error includes `path`, `expected-class`, and a human-readable `message`. `actual-class` is present only for `wrong-type`. A pair of calls is not one transaction: if the texture assignment succeeds and the material assignment fails, the new texture stays assigned.

## Write a uniform on one instance

```terrane
from /streaky/godot import set-private-shader-float, set-shader-float

# Once, when this object first needs independent parameters:
set-private-shader-float; sprite, 'intensity', 1.0
# Later, reuse the assigned copy instead of duplicating it again:
set-shader-float; sprite, 'intensity', 0.0
```

`set-private-shader-float` shallow-copies the assigned `ShaderMaterial`, writes the value, and replaces the material on just this node. The shader and referenced textures remain shared. `set-shader-float` writes to the assigned material in place: if it is still shared, the change affects all its users. Use the case-sensitive name of a regular float uniform declared by the shader; these helpers do not reflect or validate shader declarations or edit the shader. An unavailable node/material, invalid name, or failed copy or engine call throws `scene-error`. These calls run on the scene thread. If you control the shader, Godot's per-instance uniforms are another way to avoid duplicating a material; shallow duplication also works with an existing shader that declares a regular material uniform.

[Signal Run](../examples/round) instances its relay light prefab with two sprites that share a texture and material. The pickup makes one light's material private; the game's one-shot timer resets only that material. The library does not choose the colors, asset paths, or timing.

### Native boundary

The minimal gdext feature set omits `Sprite2D`, `Texture2D`, `Material`, and `ShaderMaterial`. The package keeps the loader's untyped `Gd<Resource>`, runtime class validation, shallow duplication, and guarded native node lookup together. These object handles are neither handed to Terrane callers nor retained across calls; the public operations exchange only checked node identities and source values.

Run the [external consumer fixture](../examples/round/tests/materials) with `bash examples/round/tests/materials/test.sh` from the package root. It checks typed errors and unchanged resource assignments using stock headless Godot.
