extends SceneTree

const Shots = preload("res://core/shots/shot_runner.gd")
const SessionState = preload("res://core/session.gd")
const FRAMES := 600
const WARMUP := 120

var _frames := FRAMES
var _gate := true
var _samples: Array[Vector2] = []
var _totals: Array[float] = []
var _warnings: Array[String] = []


func _parse_options(args: PackedStringArray) -> bool:
	if args.size() > 8 and not args[8].is_empty():
		if not args[8].is_valid_int() or args[8].to_int() <= 0:
			printerr("Expected a positive integer frame count: ", args[8])
			return false
		_frames = args[8].to_int()
	if args.size() > 9 and not args[9].is_empty():
		if args[9] == "no-gate":
			_gate = false
		elif args[9] != "gate":
			printerr("Expected gate or no-gate: ", args[9])
			return false
	return true


func _initialize() -> void:
	await process_frame
	var args := OS.get_cmdline_user_args()
	var preset := args[0]
	var session := root.get_node("Session") as SessionState
	if preset not in session.graphics.ROWS or RenderingServer.get_current_rendering_method() != "forward_plus":
		printerr("Expected a valid desktop preset and Forward+")
		quit(1)
		return
	if not _parse_options(args):
		quit(1)
		return
	var dimensions := args[1].split("x")
	var view := SubViewport.new()
	view.size = Vector2i(dimensions[0].to_int(), dimensions[1].to_int())
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(view)
	var hour := 23.0 if args[7] in ["meridian", "selva"] else 12.0
	var rain := args[2] == "reading-rain"
	var dusk := args[2] == "dusk-transition"
	var rain_camera := "shot_veranda" if args[7] == "selva" else "shot_reading_room"
	var dusk_camera := "shot_arrival" if args[7] == "selva" else "shot_meridian"
	var camera := Shots.prepare(view, session, {"world": args[7], "atmosphere": rain or dusk,
		"camera": rain_camera if rain else (dusk_camera if dusk else "shot_arrival"),
		"preset": preset, "fixture": "desk", "seed": 41, "time": 12.0 if dusk else hour,
		"weather": "rain" if rain else "clear", "reduced_motion": false})
	if not camera:
		quit(1)
		return
	if args[7] == "testbench":
		session.graphics.select(preset)
		session.graphics.apply(view, view.find_world_3d().environment)
	await _measure(view, camera, args[2], args[7])
	quit(_write_results(args))


func _measure(view: SubViewport, camera: Camera3D, path: String, world: String, subject: Node3D = null) -> void:
	var rid := view.get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(rid, true)
	var start := camera.global_position
	if not subject:
		subject = view.find_child("desk_slot_*", true, false) as Node3D
	var desk := subject.global_position + Vector3.UP
	var sky := view.find_child("Atmosphere", true, false)
	var last := 0
	for frame in range(-WARMUP, _frames):
		_pose(frame, camera, path, world, start, desk, sky)
		await RenderingServer.frame_post_draw
		var now := Time.get_ticks_usec()
		if frame >= 0:
			var cpu := RenderingServer.viewport_get_measured_render_time_cpu(rid)
			var gpu := RenderingServer.viewport_get_measured_render_time_gpu(rid)
			if gpu <= 0 and _warnings.is_empty():
				_warnings.append("GPU timestamps unavailable; CPU-only for affected frames")
			_totals.append((now - last) / 1000.0)
			_samples.append(Vector2(cpu, gpu))
		last = now


func _pose(frame: int, camera: Camera3D, path: String, world: String, start: Vector3, desk: Vector3, sky: Node) -> void:
	var t := maxf(frame, 0) / maxf(_frames - 1, 1)
	match path:
		"orbit": camera.global_position = desk + Vector3(0, 0.65, 3).rotated(Vector3.UP, t * TAU)
		"walk-to-desk", "reading-rain": camera.global_position = start.lerp(desk + Vector3(0, 0.65, 1), t)
		"arrival": camera.global_position = start + Vector3.FORWARD * t
		"dusk-transition":
			if sky and sky.has_method(&"dusk"):
				sky.call(&"dusk", t)
	if path not in ["arrival", "dusk-transition", "desk-focus"] or world == "testbench":
		camera.look_at(desk)


static func _low_fps(sorted_totals: Array[float], tail_count: int) -> float:
	var count := mini(maxi(tail_count, 1), sorted_totals.size())
	var sum := 0.0
	for index in range(sorted_totals.size() - count, sorted_totals.size()):
		sum += sorted_totals[index]
	var avg_ms := sum / count
	return 1000.0 / avg_ms if avg_ms > 0.0 else 0.0


func _write_results(args: PackedStringArray) -> Error:
	var count := _totals.size()
	if count == 0 or count != _samples.size():
		return FAILED
	var csv := FileAccess.open(args[3].path_join("frames.csv"), FileAccess.WRITE)
	if not csv:
		return FileAccess.get_open_error()
	csv.store_line("frame,cpu_ms,gpu_ms,total_ms")
	for frame in count:
		var sample := _samples[frame]
		var gpu := str(sample.y) if sample.y > 0 else ""
		csv.store_csv_line(PackedStringArray([str(frame), str(sample.x), gpu, str(_totals[frame])]))
	csv.close()
	_totals.sort()
	var summary := {"world": args[7], "path": args[2], "preset": args[0], "resolution": args[1],
		"max_ms": _totals.back(),
		"frames": count, "commit": args[4], "machine": args[5], "kernel": args[6],
		"cpu": OS.get_processor_name(), "gpu": RenderingServer.get_video_adapter_name(),
		"driver": " ".join(OS.get_video_adapter_driver_info()), "warnings": _warnings,
		"backend": RenderingServer.get_current_rendering_driver_name(),
		"display_driver": DisplayServer.get_name()}
	for p: int in [50, 95, 99]:
		summary["p%d_ms" % p] = _totals[ceili(count * p / 100.0) - 1]
	summary["p99_9_ms"] = _totals[(count * 999 + 999) / 1000 - 1]
	var p50_ms: float = summary.p50_ms
	summary["median_fps"] = 1000.0 / p50_ms if p50_ms > 0.0 else 0.0
	summary["low_1_fps"] = _low_fps(_totals, (count + 99) / 100)
	summary["low_0_1_fps"] = _low_fps(_totals, (count + 999) / 1000)
	var file := FileAccess.open(args[3].path_join("summary.json"), FileAccess.WRITE)
	if not file:
		return FileAccess.get_open_error()
	file.store_line(JSON.stringify(summary, "\t"))
	file.close()
	if args[2] == "dusk-transition" and summary.max_ms > 33.0:
		printerr("Dusk frame exceeded 33 ms: ", summary.max_ms)
		if _gate:
			return FAILED
	if args[2] == "reading-rain" and summary.p99_ms > 16.7:
		printerr("Reading Room rain p99 exceeded 16.7 ms: ", summary.p99_ms)
		printerr("If the GPU was shared, compare base and change under similar load. ",
			"Rerun on the otherwise idle reference desktop for absolute p99.")
		if _gate:
			return FAILED
	return OK
