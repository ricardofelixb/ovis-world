# Pixel Office cast · Godot 4.8

Instance `res://characters/cast/cast.tscn` on the main thread. Put its Node3D origin at seat-top centre, +Y up, +Z toward the keyboard. Neutral eyes sit 0.50 m above the seat. Allow 0.55 m seated width, extra elbow room during waves and 0.86 m overhead. Key tops meet the hands at local `Vector3(±0.112, 0.12, 0.30)`. Scale the root uniformly for helpers. The scene adds no lights, props, network access or status source.

```gdscript
const Cast = preload("res://characters/cast/cast.gd")

func add_pet(seat_top: Node3D, viewer: Node3D) -> void:
	var pet := preload("res://characters/cast/cast.tscn").instantiate() as Cast
	pet.set_species(&"penguin")
	seat_top.add_child(pet)
	pet.set_attention(pet.to_local(viewer.global_position))
```

- `set_species(value: StringName)` selects Codex `bot` by default, Pi `pi`, Claude `crab` (a square block on four legs), OpenCode `penguin`, Antigravity `arch` or Hermes `herald`. Other names do nothing. Route sheep separately. Select before adding to avoid building the default first.
- `set_mood(value: StringName)` defaults to `content`. Send `stab` on actual output, not on a timer. Each call permits 0.85 s of alternating taps, then hands stay on the keys. `angry` asks once and holds a hand up. `happy` cheers once and settles. Repeating either does not restart it. Send `content` to rest and rearm. Unknown moods rest.
- `set_attention(target_local: Vector3)` takes a point in seat space. Eyes lead the head. Use `(0, 0.5, 1)` for straight ahead.
- `set_speaking(amount: float)` takes the actual speech envelope clamped to 0 through 1. Send 0 at silence. It drives the screen meter, beak or mouth.
- `set_reduced_motion(enabled: bool)` disables frame updates and shows static poses. Explicit inputs still apply. For offline use `content`, speech 0 and reduced motion.

`sculpt.gd` builds the parts once per species. Each joint batches its trim into one indexed mesh. `finish.gdshader` reads dye from vertex color and finish ID from UV.x. Meshes and paint are shared, never pose them by editing resources.

Run the strict parse and smoke checks from the repository root with Godot 4.8 on `PATH`. The check runs the cast against the Meridian desk in `game/` so gaze and reach use its actual seat and monitor positions.

```sh
bash art/cast/check.sh
```

Expect `Cast smoke passed` and exit 0. It checks all six rigs, seat fit, gaze, keyboard reach, reduced motion, animated hand movement and mesh reuse. For visual inspection use Forward+ with a warm front key and a cool back light. Check the feather fan, stitched bib and the seam in Claude's block from the side as well as the front.
