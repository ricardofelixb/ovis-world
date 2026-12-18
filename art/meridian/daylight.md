# Meridian daylight bake

Use the same `game/worlds/meridian/studio.scn` and `NightGI` node paths as the night bake. Rebuild both after changing the static mesh UVs. The desk keeps its own lightmap. `day.lmbake` is a native Godot 4.8 bake, not a backplate.

1. In a disposable copy of `meridian.tscn`, clear `NightGI.light_data`. Keep the studio hierarchy, probe and atlas settings. Set shadowmask to Overlay and environment to Custom Color (0.83, 0.91, 1.0), energy 2.3.
2. Disable baking on all house lights and emission on the studio materials. Add a shadowed Dynamic DirectionalLight3D aimed along (0, -0.86, 0.52). Set indirect energy to zero: only skylight bounces, so the sun can move without leaving a second pool on the parquet.
3. Select NightGI and Bake Lightmaps into a temporary `.lmbake`. The result must have both lightmap and shadowmask textures. For each `TextureLayered` in both arrays, copy `get_layer_data(i)` for all layers in order into a new `Texture2DArray` with `create_from_images`. Assign the packed arrays to the bake and use `ResourceSaver.save` with `FLAG_COMPRESS` to write `res://worlds/meridian/day.lmbake`. Check it loads without external dependencies. Do not save the temporary scene or raw atlases.
4. Check both sun angles and the transition with `tools/shots.sh time-weather --preset high` and `tools/perf.sh --preset high --res 2560x1440 --path dusk-transition`.
