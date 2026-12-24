extends "res://tests/case.gd"

const Runner = preload("res://core/shots/shot_runner.gd")
const SessionState = preload("res://core/session.gd")


func test_ultra_shot_replaces_low_upscaling_in_testbench() -> void:
	var view := SubViewport.new()
	(Engine.get_main_loop() as SceneTree).root.add_child(view)
	var session := SessionState.new()
	session.graphics.select("low")
	session.graphics.apply(view, null)
	var shot := {"world": "testbench", "camera": "shot_reading_room", "time": 23.0,
		"weather": "clear", "preset": "ultra", "fixture": "desk", "seed": 41}
	check(Runner.prepare(view, session, shot) != null, "prepare Ultra shot")
	check(view.scaling_3d_mode == Viewport.SCALING_3D_MODE_BILINEAR, "Ultra never downsamples with FSR")
	check(view.msaa_3d == Viewport.MSAA_4X and view.scaling_3d_scale == 1.0 and not view.use_taa,
		"testbench matches live Ultra sampling")
	view.free()
	session.free()


func test_shots_ignore_the_players_render_scale() -> void:
	for world: String in ["testbench", "meridian"]:
		var view := SubViewport.new()
		(Engine.get_main_loop() as SceneTree).root.add_child(view)
		var session := SessionState.new()
		session.graphics.select("low")
		session.graphics.set_render_scale(140)
		var shot := {"world": world, "camera": "shot_reading_room", "time": 23.0,
			"weather": "clear", "preset": "low", "fixture": "empty", "seed": 41}
		check(Runner.prepare(view, session, shot) != null, "prepare shot in " + world)
		check(is_equal_approx(view.scaling_3d_scale, 0.77) and view.scaling_3d_mode == Viewport.SCALING_3D_MODE_FSR,
			"Low starts at 77% FSR in " + world)
		view.free()
		session.free()


func test_capture_uses_the_requested_camera_light_and_fixture() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var viewport := SubViewport.new()
	tree.root.add_child(viewport)
	var session := SessionState.new()
	var shot := {"world": "testbench", "camera": "shot_reading_room", "time": 23.0,
		"weather": "rain", "preset": "low", "fixture": "desk", "seed": 41}
	var camera := Runner.prepare(viewport, session, shot)
	check(camera != null and camera.current, "requested camera must be active")
	check(camera.name == &"shot_reading_room", "do not silently use the first camera")
	var sun := viewport.find_child("Sun", true, false) as DirectionalLight3D
	check(is_equal_approx(sun.light_energy, 0.4), "time/weather applied before warmup")
	check(not viewport.use_taa and viewport.msaa_3d == Viewport.MSAA_2X, "stable low preset")
	check(session.focused_agent_key == "fixture:desk", "focus only the synthetic desk agent")
	viewport.free()
	session.free()
