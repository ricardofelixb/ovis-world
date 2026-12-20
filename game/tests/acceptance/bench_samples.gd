extends "res://core/perf/bench.gd"


# Exercise the benchmark's result writer without rendering a scene.
func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var frame_arg := args[3] if args.size() > 3 else str(FRAMES)
	var gate_arg := args[4] if args.size() > 4 else "gate"
	var writer_args := PackedStringArray(["high", "2560x1440", args[1], args[0],
		"test", "desktop", "test", "meridian", frame_arg, gate_arg])
	if not _parse_options(writer_args):
		quit(1)
		return
	var spec := args[2]
	if ":" in spec:
		for chunk in spec.split(","):
			var pair := chunk.split(":")
			var value := pair[0].to_float()
			for _i in pair[1].to_int():
				_samples.append(Vector2.ONE)
				_totals.append(value)
	else:
		var value := spec.to_float()
		for _frame in _frames:
			_samples.append(Vector2.ONE)
			_totals.append(value)
	quit(_write_results(writer_args))
