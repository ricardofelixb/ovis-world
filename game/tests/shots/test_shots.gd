extends "res://tests/case.gd"

const Runner = preload("res://core/shots/shot_runner.gd")
const SessionState = preload("res://core/session.gd")


func test_capture_uses_the_requested_camera_light_and_fixture() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var viewport := SubViewport.new()
	tree.root.add_child(viewport)
	var session := SessionState.new()
	var shot := {"world": "testbench", "camera": "shot_reading_room", "time": 23.0,
		"weather": "rain", "preset": "low", "fixture": "desk", "seed": 41}
	var camera := Runner.prepare(viewport, session, shot)
	check(camera != null and camera == viewport.get_camera_3d(), "requested camera must be active")
	check(camera.name == &"shot_reading_room", "do not silently use the first camera")
	var sun := viewport.find_child("Sun", true, false) as DirectionalLight3D
	check(is_equal_approx(sun.light_energy, 0.4), "time/weather applied before warmup")
	check(not viewport.use_taa and viewport.msaa_3d == Viewport.MSAA_2X, "stable low preset")
	check(session.focused_agent_key == "fixture:desk", "focus only the synthetic desk agent")
	viewport.free()
	session.free()
