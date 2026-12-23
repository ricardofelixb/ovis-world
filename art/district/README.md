# Meridian waterfront

Use `game/` as the Godot resource root. Place one `res://decor/district/district.tscn` at world identity, with the lobby facing −Z. The studio floor is Y = 0, the streets Y = −160 m. Leave the central 45 m radius to the studio. Set the viewing camera's far plane to 5,000 m for both ridgelines.

```gdscript
const District := preload("res://decor/district/district.gd")
const Waterfront := preload("res://decor/district/district.tscn")

func install_district() -> void:
	var district := Waterfront.instantiate() as District
	add_child(district)
	district.set_hour(23.0)
	district.set_rain(0.35)
	district.set_reduced_motion(false)
```

The seeded geometry appears at runtime. Hour wraps at 24, rain clamps to 0–1. Defaults are 23:00, dry, motion on. Reduced motion selects a fixed pose and hides the aircraft. For repeatable shots, enable it before rendering. Motion uses shader `TIME`, not a simulation or a wall clock.

Four opaque MultiMesh batches share one unlit material per district. Near blocks have roof equipment and denser lots. Distant blocks use simpler masses and filtered window light. Water reflections, daytime glass and sun occlusion approximate the skyline with a 4 m height grid. By day the towers mirror the same sky gradient as `worlds/meridian/sky.gdshader`, so change both together. This is scenery for floor 41, not street-level geometry. The host supplies sky, exposure, lighting and weather. Previewed with AgX, gentle glow and 4× MSAA.

From the repository root in a Godot 4.8 checkout with a GPU:

```sh
godot --path game --rendering-method forward_plus --resolution 320x180 --script "$PWD/art/district/test_district.gd"
```

The test compares two instances, checks studio clearance and checks both ends of every bridge. Do not use the headless dummy renderer, which discards MultiMesh transforms.

All geometry, patterns and shaders are original to Ovis World. No external art, datasets or third-party asset licenses. No separate redistribution license is granted.
