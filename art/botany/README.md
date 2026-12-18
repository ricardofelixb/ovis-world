# Meridian indoor plants

Instance `res://decor/botany/olive.tscn` or `res://decor/botany/monstera.tscn` with `game/` as the Godot resource root. Place the origin on the floor at the centre of the foot. Keep unit scale and rotate about Y. The largest split leaf faces roughly +Z. These are static props without collision.

| Scene | Height | Crown span X × Z | Pot diameter | Triangles |
| --- | ---: | ---: | ---: | ---: |
| Olive | 2.343 m | 1.79 × 1.66 m | 0.49 m | 65,820 |
| Monstera | 1.152 m | 1.23 × 1.05 m | 0.36 m | 57,170 |

Each plant uses one indexed, opaque surface with double-sided shadows. Copies share the baked mesh. Both species share `botany.tres`. The shader reads finish IDs from vertex alpha and builds grain, veins and roughness from UVs. Splits and holes are geometry, including in shadow passes. Budget the full triangle count per visible plant and shadow pass. There are no LODs, runtime scripts or texture files.

Only rebake after editing the geometry. From the repository root with Godot 4.8:

```sh
godot --headless --path game --script "$PWD/art/botany/grow.gd"
godot --headless --path game --script "$PWD/art/botany/test_placements.gd"
```

The first command replaces both compressed `.res` meshes. The second checks height, foot contact and shared meshes without rebaking.
