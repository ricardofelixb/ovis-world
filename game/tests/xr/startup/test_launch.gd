extends "res://tests/case.gd"

const Main = preload("res://main.gd")
const Fake = preload("../launch.gd")
const SessionState = preload("res://core/session.gd")


func test_explicit_paths_only() -> void:
	check(Main.requested_path([]) == "", "ordinary desktop")
	check(Main.requested_path(["--vr-path", "vr-desk"]) == "vr-desk", "offline")
	check(Main.requested_path(["--vr-path", "vr-arrival"]) == "vr-arrival", "live")
	check(Main.requested_path(["--vr-path", "unknown"]) == "", "no generic XR mode")
	check(Main.requested_path(["--vr-path"]) == "", "missing value")
	var app := Main.new()
	check(not app._open_xr(), "unconfigured runtime cannot activate")
	app.free()


func test_offline_stool_and_recovery() -> void:
	var root := (Engine.get_main_loop() as SceneTree).root
	var session := root.get_node("Session") as SessionState
	var viewport_size := root.get_visible_rect().size
	var previous := session.comfort.world
	session.comfort.world = "selva"
	for available: bool in [false, true, true]:
		var app := Fake.launch("vr-desk", available)
		var loader := app.get_node("WorldLoader") as Main.Loader
		if available:
			check(root.use_xr and loader.rig.eye == root.get_camera_3d(), "stereo owner")
			check(loader.current_world_id == &"meridian" and not app.desktop, "fixture only")
			var desk := loader.binder.stations[0]
			check(desk.cues.actor != null and session.terminal_view.row_count() >= 5, "real sheep and grid")
			var screen := desk.desk.get_node("monitor_surface") as MeshInstance3D
			var material := screen.material_override as StandardMaterial3D
			check(material.uv1_scale.x < 0.4 and session.terminal_view.monitor.window.size == session.terminal_view.grid_size,
				"frame both samples across the monitor without clipping")
			loader.rig.update_view(true, true)
			var focus := desk.desk.get_node("focus_camera") as Camera3D
			check(loader.rig.eye.global_position.is_equal_approx(focus.global_position), "guest stool height")
			check(not loader.rig.input_active, "read only")
			app.stop_xr()
			app.stop_xr()
		check(root.get_visible_rect().size == viewport_size, "restore the window render target without resizing")
		check(not root.use_xr and root.get_camera_3d() == loader.user.get_child(0), "flat camera restored")
		check(app.desktop != null and loader.current_world_id == &"selva", "saved world and desktop controls")
		check(app.starts == 0 and not session._launcher and session.terminal_view.row_count() == 0, "no host or stale rows")
		check(session.comfort.world == "selva", "preference untouched")
		app.free()
	session.comfort.world = previous
