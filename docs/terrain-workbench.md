# Terrain Workbench

![Alice's 13 edited samples form a ridge across the marked chunk boundary.](../examples/terrain/screenshots/ridge.png)

From the `terrane-godot` package root:

```sh
project=$(examples/terrain/build.sh)
godot --path "$project"
```

Use the **arrow keys** to move the brush; **E** raises it, **Q** lowers it, and **R** restores the authored heights under it. Hold **D** to drive east or **A** to drive west. **Space** returns the rig to its starting point without undoing any terrain edits. **1** selects Alice, **2** selects Bob.

## One track, two histories

Alice and Bob start on the same authored track. Raise a ridge as Alice, then switch to Bob: the ground under the brush should be flat again. Switch back to Alice, quit and reopen the workbench. Drive over the ridge to feel what the save restored, not just see it.

The base map is [Terrane source](../examples/terrain/model/src/base-map.trn), compiled into the game and never used as a save destination. The [terrain model](../examples/terrain/model/) resolves a sample by looking in the current player's overlay first, then in the base map. The file stores **replacement heights at changed map coordinates**. It is neither a copy of every sample nor a log of brush strokes. Raising and lowering a sample back to its original height removes its entry. The overlay identifies the base map and revision; the workbench does not silently apply it to a different base.

Each completed edit writes the selected profile under Godot's writable `user://` directory: `profile-a.overlay` for Alice or `profile-b.overlay` for Bob. Simply opening the track does not create a copy. The file starts with the format version, map identity and revision, followed by global sample coordinates and absolute heights in quarter-metres. An incompatible or unreadable profile must not be replaced with a blank one; the other profile remains usable.

Use one running workbench per writable profile. A save checks whether the file changed since it was loaded, then replaces it atomically so readers do not see a partial file. Those steps are not a lock: two instances editing the same profile at once can overwrite each other's changes.

For other games, `user-data-directory` in `streaky/godot` returns the absolute host path behind `user://`, or `none` if unavailable. It neither creates the directory nor falls back to the working directory. Choosing filenames and writing saves remain the game's responsibility.

The driving surface has two chunks. A brush stroke over their shared edge changes a single set of world samples. Both chunks read the same edge values when rebuilding their meshes and collision shapes; the save does not contain a left and a right copy of the seam. Brush behavior, profiles and persistence belong to the example. The [grid chunk API](grid-chunk.md) turns the supplied samples into matching visible and physical surfaces.

## Run the checks

```sh
terrane test examples/terrain/model
examples/terrain/playtest/test.sh "$project"
# Include a rendered frame on a graphical display:
examples/terrain/playtest/test.sh "$project" --capture /tmp/terrain-frames
```

The playtest deliberately uses fixed world positions and expected overlay records rather than deriving its expectations from the model. If the authored lattice changes, revisit the drive measurement windows and the expected ridge file together. The restart checks exercise `user-data-directory` through the actual profile files; they do not exercise the `none` case for an unavailable absolute path.
