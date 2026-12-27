extends "res://tests/interaction/desktop_case.gd"

const Fake = preload("../launch.gd")
var visits: Array[Node3D] = []


func _place(target: Desktop.Target, approach: Vector3) -> bool:
	check(approach == controls._target_approach(target), "live approach")
	visits.append(target.desk)
	return true


func test_hop_revalidates_lounge_seat_and_cancels_before_cover() -> void:
	var session := (Engine.get_main_loop() as SceneTree).root.get_node("Session") as SessionState
	var link := session.link
	session.link = Peer.new()
	session.link.mirror = session.mirror
	var app := Fake.launch("vr-arrival")
	var loader := app.get_node("WorldLoader") as Loader
	var binder := loader.binder
	var rig := loader.rig
	var reduced := session.reduced_motion
	session.reduced_motion = false
	controls = app.desktop
	var map := _navigation_map()
	var body := loader.user.global_transform
	rig.update_view(true, true)
	session.link.state = SessionState.Link.State.READY
	session.link.host_state = "connected"
	session.mirror.apply({"type":"world.snapshot", "rev":session.mirror.rev + 1,
		"machines":{"m":{"state":"connected", "freshness":"live"}},
		"agents":{"a":{"key":"a", "label":"Atlas", "machineId":"m", "workspaceId":"w", "paneId":"p",
			"terminalId":"t", "agentKind":"pi", "attention":"waiting", "freshness":"live", "needsYou":true}}})
	app._route_frame()
	check(app.lines.is_empty(), "connected behind the lift doors is not ready")
	controls.advance(3)
	controls.advance(2)
	app._route_frame()
	check(app.lines == ["OVIS_VR_ROUTE ready"], "wait for open doors")
	controls.xr_cover = func() -> void: pass
	controls.xr_place = _place
	rig.input_active = true
	controls._hop_lead(1)
	check(controls._visit_pending(), "hop waits for XR cover")
	binder.prepare_lounge()
	check(binder.move_lead("a", 13, map), "seat changes in transit")
	controls._visit()
	check(visits.is_empty(), "stale desk rejected")
	controls._jump_to("a")
	check(controls._visit_pending(), "laptop jump")
	session.input_focus_changed.emit(false)
	check(not controls._visit_pending() and not rig.input_active, "focus loss cancels pending placement")
	rig.input_active = true
	controls._visit()
	check(visits.is_empty(), "late cover callback does not move")
	controls._hop_lead(1)
	controls._visit()
	check(visits == [binder.desk_for_agent("a")] and visits[0].has_node("monitor_surface"), "current laptop")
	check(body == loader.user.global_transform and not controls.walk.seated and session.focused_agent_key.is_empty(), "no automatic motion or terminal")
	app.free()
	NavigationServer3D.free_rid(map)
	session.reduced_motion = reduced
	session.link = link
	session.mirror.apply({"type":"world.snapshot", "rev":session.mirror.rev + 1, "machines":{}, "agents":{}})
