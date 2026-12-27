extends "res://tests/case.gd"

const Fake = preload("../launch.gd")
const Loader = preload("res://core/world_loader.gd")
const SessionState = preload("res://core/session.gd")
const StartingFloor = preload("res://core/arrival/starting_floor.gd")


func test_lift_waits_for_pose_and_never_drives_head() -> void:
	var app := Fake.launch("vr-arrival")
	var loader := app.get_node("WorldLoader") as Loader
	var rig := loader.rig
	var desktop := app.desktop
	var lift := desktop.lift
	var root := app.get_viewport()
	var session := app.get_node("/root/Session") as SessionState
	var before := loader.user.global_transform
	check(desktop.rig == rig and desktop.audio and loader.binder.range_eye == rig.eye, "one shared rig")
	check(root.get_camera_3d() == rig.eye and desktop.walk.eye == loader.user.get_child(0), "flat camera not active")
	check(not lift._warmup_cam and lift._eye == rig.eye, "no warmup takeover")
	check(lift._port and lift._starboard and lift._port.position.x > 1.0, "cab shut")
	desktop.advance(8.0)
	check(not lift.done and rig.cover.visible, "wait for a head pose")
	rig.eye.transform = Transform3D(Basis(Vector3.UP, 1.7), Vector3(0.27, 1.43, 1.2))
	rig.update_view(true, false)
	desktop.advance(8.0)
	check(is_zero_approx(lift._elapsed), "visible without input focus pauses lift")
	rig.update_view(true, true)
	var head := rig.eye.transform
	check(rig.eye.global_position.is_equal_approx(before.origin + Vector3.UP * 1.65), "no double height")
	desktop.advance(2.4)
	rig.update_view(false, false)
	desktop.advance(4.0)
	check(not lift.done and rig.cover.visible, "tracking loss masks and pauses opening")
	rig.update_view(true, true)
	desktop.advance(0.45)
	check(lift._port.position.x > 0 and lift._port.position.x < 1.21, "physical doors open part way")
	desktop.advance(1.5)
	desktop.advance(1.5)
	desktop._open_overview()
	loader.switch_to(&"testbench")
	check(lift.done and is_zero_approx(lift._port.position.x), "doors open")
	check(loader.user.global_transform == before and rig.eye.transform == head, "no step, seat or forced turn")
	check(root.get_camera_3d() == rig.eye and not desktop.overview.visible and loader.current_world_id == &"meridian", "lock view")
	var env := (loader.world.get_node("WorldEnvironment") as WorldEnvironment).environment
	var graphics := session.graphics
	var preset := graphics.preset
	var scale := graphics.render_scale
	graphics.render_scale = 73
	graphics.apply(root, env)
	check(root.msaa_3d == Viewport.MSAA_4X and root.scaling_3d_scale == 1.0 and not env.glow_enabled and not env.ssr_enabled and not env.volumetric_fog_enabled, "native stereo sampling")
	check(graphics.preset == preset and graphics.render_scale == 73, "transient")
	graphics.render_scale = scale
	app.stop_xr()
	app.stop_xr()
	check(app.lines == ["OVIS_VR_ROUTE interrupted"], "abort before first frame never starts the timer")
	check(not loader.rig and not root.use_xr and app.starts == 1, "clean stop never restarts host")
	check(root.get_camera_3d() == loader.user.get_child(0), "flat eye after teardown")
	app.free()


func test_late_floor_snapshot_in_reduced_motion() -> void:
	var app := Fake.launch("vr-arrival")
	var loader := app.get_node("WorldLoader") as Loader
	var session := app.get_node("/root/Session") as SessionState
	var desktop := app.desktop
	var path := "user://xr-floor.json"
	var machines := {"a":{"state":"connected"}, "b":{"state":"connected"}}
	var seats := StartingFloor.Seating.new()
	seats.reconcile({}, "", Vector2i.ZERO, machines)
	check(StartingFloor.new(seats, path).toggle(2), "star")
	desktop.lift.restore(StartingFloor.new(loader.binder.seating, path))
	var reduced := session.reduced_motion
	session.reduced_motion = true
	var start := loader.user.global_transform
	loader.rig.update_view(true, true)
	desktop.advance(3.0)
	desktop.advance(2.0)
	check(desktop.lift.done, "open offline")
	app.draw_frame()
	check(app.lines.is_empty(), "open doors are not a live presentation")
	session.link.state = SessionState.Link.State.READY
	session.link.host_state = "connected"
	session.mirror.apply({"type":"world.snapshot", "rev":1, "machines":machines, "agents":{}})
	check(loader.binder.current_floor == 2 and loader.user.global_transform == start, "late snapshot restores floor without moving")
	check(app.lines.is_empty(), "snapshot alone is not a drawn frame")
	app.draw_frame(0)
	check(app.lines.is_empty(), "a skipped XR draw cannot present the delayed snapshot")
	app.draw_frame()
	check(app.lines == ["OVIS_VR_ROUTE ready"] and not loader.rig.eye.compositor, "first stereo draw retires the hook")
	app.draw_frame(0)
	check(app.lines == ["OVIS_VR_ROUTE ready"], "start once after delayed floor presentation")
	session.input_focus_changed.emit(false)
	check(app.lines == ["OVIS_VR_ROUTE ready", "OVIS_VR_ROUTE interrupted"], "focus loss interrupts the run immediately")
	session.reduced_motion = reduced
	session.link.state = SessionState.Link.State.STOPPED
	session.link.host_state = ""
	app.free()
	DirAccess.remove_absolute(path)
