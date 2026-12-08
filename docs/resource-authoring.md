# Author a reusable Theme in Terrane

The `streaky/godot-authoring` package writes Godot 4 text resources for `Theme`. A `theme-resource-ref` wraps a `project-file-ref` for an asset such as `res://themes/shared.tres`. It identifies the project file, not the tool that created it: scenes can point to a Theme written by Terrane or saved separately in Godot.

## Describe and reference a Theme

Build an `authored-theme` from its `theme-resource-ref` and a list of `theme-item` values. Each item names a control type (such as `Label`) and an item (such as `font_color`) and supplies one of these `theme-value` variants:

| Variant | Value |
| --- | --- |
| `color` | Four finite `float64` RGBA components, subject to Godot's `Color` precision and range |
| `integer-constant` | A signed `int32`, for example `Label`'s `line_spacing` |
| `font-size` | A positive `int32` pixel size |

`write-theme-resource` takes a text sink with the same signature as `write-scene-2d` and writes items in list order. Type and item names use nonempty ASCII letters, digits or underscores. The same type, category and name may occur only once. The writer validates the entire description before calling the sink; it does not open files. Publish its output under the path in the Theme reference. The supported format does not include fonts, icons, styleboxes, custom resources, or arbitrary property lines.

Give `authored-node-kind-2d::themed-control` the same `theme-resource-ref` to put a `Control` with that Theme in a [saved scene](scene-authoring.md). Within each scene, repeated references to the same path share one external resource declaration. Across scenes Godot loads the external resource by its project path. Optional positions on these controls use zero-anchor offsets; the writer does not author container or anchor layouts. The scene writer does not open the referenced file or check its contents; Godot must be able to load a `Theme` at that path.

## Try the generated and hand-authored versions

From the Godot package root, run:

```sh
python3 examples/shared-theme/test.py
```

The test builds the [Terrane consumer](../examples/shared-theme/src/main.trn) and uses only disposable project directories. It checks reproducible Theme and scene bytes and then runs stock Godot headlessly. Two distinct scenes resolve the same Theme instance and read back the authored values. A second run replaces `res://shared.tres` with the [hand-authored Theme](../examples/shared-theme/game/shared.tres): the scene constructors and files are unchanged, and both scenes see the replacement values.

To inspect the generated project yourself, prepare an empty stage and copy the static project settings into it:

```sh
generator=$(terrane build examples/shared-theme)
stage=$(mktemp -d)
cp examples/shared-theme/game/project.godot "$stage/"
"$generator" "$stage" generated
```

For a static Theme, use a fresh stage, copy `game/shared.tres` there as `shared.tres`, and pass `static` instead. The example creates only new output files and does not overwrite assets.
