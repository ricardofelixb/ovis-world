extends "res://core/perf/bench.gd"


# Exercise the benchmark's result writer without rendering a scene.
func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	for frame in FRAMES:
		_samples.append(Vector2.ONE)
		_totals.append(args[2].to_float())
	quit(_write_results(PackedStringArray(["high", "2560x1440", args[1], args[0],
		"test", "desktop", "test", "meridian"])))
