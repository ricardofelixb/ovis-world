extends "res://tests/case.gd"

const Office = preload("res://tests/interaction/test_office_overview.gd")
const Reader = preload("res://xr/reading/reader.gd")
const Target = preload("res://core/interaction/interactable.gd")

var office: Office
var reader: Reader
var eye: Camera3D


func _start(standalone := false) -> void:
	office = Office.new()
	office._office()
	# The fixture replaces the autoload's link with a recording peer.
	office.peer.received.connect(office.session._terminal_frame)
	office.peer.state_changed.connect(office.session._link_changed)
	eye = Camera3D.new()
	office.loader.world.add_child(eye)
	reader = Reader.new()
	office.loader.world.add_child(reader)
	var pointer := office.controls.pointer
	if standalone:
		pointer = Reader.StationPointer.new(office.loader.binder, office.loader.world)
	reader.setup(office.session, office.loader.binder, eye, pointer, office.controls.terminal)
	office.peer.frames.clear()


func _point(key: String) -> Reader.Aim:
	var target := office.controls._people[key]
	var center := target.bounds.get_center()
	eye.global_position = center + target.desk.global_basis.z * 1.5 + Vector3.UP * 0.3
	eye.look_at(center)
	var origin := eye.global_position + eye.global_basis.x * 0.2
	return Reader.Aim.new(origin, origin.direction_to(center))


func _select(ray: Reader.Aim) -> bool:
	ray.pressed = false
	reader.aim(ray)
	ray.pressed = true
	reader.aim(ray)
	return reader.focus_intent()


func _events() -> Array:
	var events := []
	for frame in office.peer.frames:
		if frame.type == "focus.set":
			events.append(frame.agent_key)
		elif str(frame.type).begins_with("terminal."):
			events.append(frame.type)
	return events


func test_only_the_neutral_then_pressed_source_can_select_a_live_target() -> void:
	_start()
	var controller := _point("a")
	var hand := Reader.Aim.new(controller.origin, controller.direction, true)
	controller.pressed = true
	check(reader.aim(controller, hand) == "a" and not reader.focus_intent(), "ignore held trigger on acquisition")
	controller.pressed = false
	reader.aim(controller, hand)
	check(not reader.focus_intent(), "a pinch cannot steal a tracked controller")
	controller.pressed = true
	reader.aim(controller, hand)
	check(reader.focus_intent() and not reader.focus_intent(), "one trigger edge")
	reader.release()
	reader.aim(null, hand)
	check(not reader.focus_intent(), "switching to an already pinched hand is neutral-gated")
	hand.pressed = false
	reader.aim(null, hand)
	hand.pressed = true
	reader.aim(null, hand)
	check(reader.focus_intent(), "fresh pinch selects")
	reader.release()
	check(_events() == ["a", null, "a", null], "watch and depart only, no input or Escape: %s" % [_events()])
	office._teardown()


func test_both_origins_must_reach_the_same_unobstructed_seat_and_stay_current() -> void:
	_start()
	var ray := _point("a")
	var pointer := office.controls.pointer
	var target := office.controls._people["a"]
	var center := target.bounds.get_center()
	var near_eye := eye.global_position
	var blocker := Target.new(near_eye.lerp(center, 0.1), Vector3.ONE * 0.08)
	pointer.walls.append(blocker.bounds)
	check(not _select(ray), "eye behind a wall, clear controller")
	pointer.walls.pop_back()
	blocker.max_distance = 0.01
	pointer.targets.append(blocker)
	check(not _select(ray), "nearer target occludes the eye even outside its own action range")
	blocker.bounds.position += (ray.origin - near_eye) * 0.9
	check(not _select(ray), "nearer target occludes the controller")
	pointer.targets.erase(blocker)
	pointer.walls.append(blocker.bounds)
	check(not _select(ray), "controller behind a wall, clear eye")
	pointer.walls.pop_back()
	check(not _select(Reader.Aim.new(ray.origin - ray.direction * 9, ray.direction)), "distant ray, near eye")
	eye.global_position += Vector3.UP * 9
	check(not _select(ray), "near ray, distant eye")
	eye.global_position = near_eye
	target.max_distance = 0.2
	check(not _select(ray), "honor the target's tighter reach")
	target.max_distance = INF
	check(_events().is_empty(), "no transient watch for a blocked selection")
	check(_select(ray), "both origins clear")
	pointer.walls.append(AABB(near_eye - Vector3.ONE * 0.1, Vector3.ONE * 0.2))
	check(not reader.validate() and _events() == ["a", null], "eye cannot keep reading through a partition")
	pointer.walls.pop_back()
	check(_select(ray), "fresh edge after obstruction")
	pointer.targets.erase(target)
	check(not reader.validate() and office.session.focused_agent_key.is_empty(), "lost pointer target")
	office._teardown()


func test_standalone_pointer_stops_at_the_vacant_monitor_before_desk_one() -> void:
	_start(true)
	var stations := office.loader.binder.stations
	check(stations[0].key == "a" and stations[2].key.is_empty(), "desk one occupied, desk three empty")
	var glass := stations[2].desk.get_node("monitor_surface") as MeshInstance3D
	var target := office.controls._people["a"].bounds.get_center()
	eye.global_position = glass.global_position + target.direction_to(glass.global_position)
	var origin := eye.global_position + Vector3.RIGHT * 0.08
	for point: Vector3 in [eye.global_position, origin]:
		check(glass.get_aabb().intersects_segment(glass.to_local(point), glass.to_local(target)) != null,
			"sightline crosses the vacant monitor")
	check(not _select(Reader.Aim.new(origin, origin.direction_to(target))) and _events().is_empty(),
		"vacant desk occludes without selecting or starting a watch")
	office._teardown()


func test_helper_identity_includes_parent_live_state_and_never_follows_new_focus() -> void:
	_start()
	var agents := office.session.mirror.agents.duplicate(true)
	var lead: Dictionary = agents.a
	agents["helper"] = lead.merged({"key":"helper", "paneId":"ph", "terminalId":"th",
		"helper":true, "parentKey":"a"}, true)
	office._roster(agents)
	var ray := _point("helper")
	check(_select(ray) and _events() == ["helper"], "miniature beats its own desk")
	agents.a.freshness = "stale"
	office._roster(agents)
	check(not reader.validate() and not _select(ray), "stale parent blocks continued and new watches")
	agents.a.freshness = "live"
	office._roster(agents)
	ray.pressed = false
	reader.aim(ray)
	ray.pressed = true
	reader.aim(ray)
	agents.a.terminalId = "new"
	office._roster(agents)
	check(not reader.focus_intent(), "a pending edge cannot migrate to a new parent terminal")
	check(_select(ray), "new edge on the rebound helper")
	office.session.focus("a")
	reader.release()
	check(office.session.focused_agent_key == "a", "never depart another owner's watch")
	office.session.depart()
	check(_select(ray), "helper available again")
	office.session.notification(MainLoop.NOTIFICATION_APPLICATION_FOCUS_OUT)
	check(office.session.focused_agent_key.is_empty() and not _select(ray), "blur revokes immediately")
	office.session.notification(MainLoop.NOTIFICATION_APPLICATION_FOCUS_IN)
	check(_select(ray), "new press after resume")
	office.loader.binder.travel(2)
	check(not reader.validate() and not _select(ray), "never follow to another floor")
	office._teardown()


func test_standalone_pointer_waits_for_laptop_and_cancels_pending_grant_on_move() -> void:
	_start(true)
	var binder := office.loader.binder
	var map := office._navigation_map()
	binder.prepare_lounge()
	office.session.reduced_motion = false
	check(_select(_point("a")), "standalone pointer sees the original desk")
	binder.move_lead("a", 14, map)
	var seat := binder.stations[13]
	var screen := seat.desk.get_node("monitor_surface") as MeshInstance3D
	var ray := _point("a")
	check(not reader.validate() and seat.trip != null and not _select(ray), "reservation is not a seated agent")
	for i in 1800:
		if not seat.trip:
			break
		binder._process(1.0 / 30)
	check(not screen.visible and not _select(ray), "wait for the lid, not just the end of the walk")
	for i in 30:
		binder._process(1.0 / 30)
	ray.direction = ray.origin.direction_to(screen.global_position)
	check(screen.visible and _select(ray) and reader.focused_key == "a", "actual open laptop")
	check(_events() == ["a", null, "a"], "no automatic grant")
	eye.look_at(screen.global_position)
	reader.enlarge(true)
	check(not reader.panel.visible, "do not enlarge the idle card while waiting for the first grid")
	_grid("a")
	var local := reader.panel.to_local(screen.global_position)
	check(reader.panel.visible and local.z < -0.10, "leave clearance in front of the physical laptop: %s" % local)
	check(reader.panel.material_override == screen.material_override, "laptop and enlarged view share the display")
	reader.request_grant()
	check(str(_events().back()) == "terminal.begin", "explicit grant only")
	var request: Dictionary = office.peer.frames.back()
	check(not request.has("cols") and not request.has("rows"), "XR grant keeps the observed grid")
	binder.move_lead("a", 3, map)
	check(not reader.validate() and reader.focused_key.is_empty() and not reader.panel.visible,
		"depart on move before the lid closes")
	office.peer.received.emit({"type":"terminal.state", "agent_key":"a", "ready":true, "input_id":"late"})
	reader.request_grant()
	check(_events() == ["a", null, "a", "terminal.begin", null, "terminal.end"], "late grant cannot resume or resize")
	office.session.reduced_motion = true
	binder.move_lead("c", 14, map)
	binder._process(0)
	ray = _point("c")
	check(_select(ray) and reader.focused_key == "c", "only a fresh press reads the new occupant")
	office.peer.state_changed.emit()
	check(not reader.validate() and reader.focused_key.is_empty(), "disconnect invalidates the watch")
	office._teardown()
	NavigationServer3D.free_rid(map)


func test_drive_is_optional_and_even_a_verified_grant_ends_on_tracking_loss() -> void:
	_start(true)
	var machine: Dictionary = office.session.mirror.machines.m1
	machine.drive = false
	var ray := _point("a")
	check(_select(ray), "live read-only agent")
	reader.request_grant()
	check(reader.validate() and _events() == ["a"], "no drive permission, no grant")
	machine.drive = true
	reader.request_grant()
	office.peer.received.emit({"type":"terminal.state", "agent_key":"a", "ready":true, "input_id":"active"})
	_grid("a")
	reader.enlarge(true)
	reader.zoom(2)
	reader.scroll(Vector2i(1, -1))
	reader.aim(null, Reader.Aim.new(Vector3.INF, Vector3.ZERO, true))
	check(not reader.panel.visible and _events() == ["a", "terminal.begin", null, "terminal.end"],
		"tracking loss cancels without terminal input or resize")
	machine.state = "disconnected"
	check(not _select(ray), "a cached live row cannot reopen a disconnected machine")
	office._teardown()


func test_read_only_scroll_reaches_history_then_returns_to_live_output() -> void:
	_start(true)
	office.session.mirror.machines.m1.drive = false
	check(_select(_point("a")), "observe without a grant")
	var view := office.session.terminal_view
	var live := {"type":"desk.terminal.grid", "agent_key":"a", "seq":1, "cols":80, "rows":2,
		"runs":[[[0, "recent"]], [[0, "live"]]]}
	office.peer.received.emit(live)
	check(view.monitor.window.size == view.grid_size, "no local rows to pan")
	reader.scroll(Vector2i.UP)
	var request: Dictionary = office.peer.frames.back()
	if request == {"v":1, "type":"terminal.scroll", "agent_key":"a", "lines":1}:
		office.peer.received.emit(live.merged({"seq":2, "runs":[[[0, "older"]], [[0, "recent"]]]}, true))
	check("".join(view.row_data(0).tx_s) == "older", "recover a row above the live grid")
	reader.follow()
	request = office.peer.frames.back()
	check(request == {"v":1, "type":"terminal.scroll", "agent_key":"a", "lines":0},
		"follow requests the live bottom")
	office.peer.received.emit(live.merged({"seq":3}, true))
	check(view.monitor.following and "".join(view.row_data(1).tx_s) == "live", "return to the live bottom")
	check(_events() == ["a", "terminal.scroll", "terminal.scroll"], "observer scroll only")
	office._teardown()


func _grid(key: String) -> void:
	var runs := []
	for y in 96:
		runs.append([[0, "%02d  build / reader    " % y + "PASS  3.42 ms    ".repeat(8)]])
	office.peer.received.emit({"type":"desk.terminal.grid", "agent_key":key, "seq":1,
		"cols":160, "rows":96, "fixed":true, "runs":runs, "cursor":{"visible":true, "x":12, "y":91}})


func _guest() -> MeshInstance3D:
	var desk := office.controls._people["a"].desk
	var screen := desk.get_node("monitor_surface") as MeshInstance3D
	eye.global_transform = (desk.get_node("focus_camera") as Camera3D).global_transform
	check(_select(Reader.Aim.new(eye.global_position, -eye.global_basis.z)), "watch from the guest stool")
	eye.global_position -= eye.global_basis.z * 0.23
	eye.look_at(screen.global_position)
	return screen


func test_guest_lean_keeps_the_panel_in_front_of_the_monitor_for_both_eyes() -> void:
	_start(true)
	var screen := _guest()
	_grid("a")
	reader.enlarge(true)
	var head := eye.global_transform
	var panel := reader.panel
	check(panel.visible, "panel open after leaning")
	var width := panel.global_basis.x.length() * panel.get_aabb().size.x
	var glass := screen.get_aabb().size.x
	check(width > glass or is_equal_approx(width, glass), "avoid a second border of live text")
	for side: float in [-0.032, 0.032]:
		eye.global_position = head.origin + head.basis.x * side
		check(reader.validate(), "valid seated watch")
		var origin := screen.to_local(eye.global_position)
		for corner in 4:
			var point := panel.to_global(panel.get_aabb().get_endpoint(corner * 2))
			check(screen.get_aabb().intersects_segment(origin, screen.to_local(point)) == null,
				"monitor blocks panel corner %d from eye %s" % [corner, side])
	office._teardown()


func test_enlargement_shares_the_live_crop_without_reprojecting_or_resizing() -> void:
	_start(true)
	var ray := _point("a")
	var surface := office.controls._people["a"].desk.get_node("monitor_surface") as MeshInstance3D
	var idle := surface.material_override
	var view := office.session.terminal_view
	var head := eye.global_transform
	reader.aim(ray)
	check(reader.beam.is_visible_in_tree(), "visible tracked aim")
	check(_select(ray), "watch")
	_grid("a")
	check(not reader.panel.visible and surface.material_override != idle, "monitor by default")
	var rows := view.monitor.window.size.y
	var pixels := view.size
	var contrast := view.high_contrast
	view.high_contrast = true
	reader.enlarge(true)
	var panel := reader.panel
	var pose := panel.global_transform
	var glass := panel.material_override as StandardMaterial3D
	check(panel.is_visible_in_tree() and surface.material_override == glass and glass.albedo_texture == view.get_texture(),
		"same contrast-filtered viewport and material")
	check(eye.global_transform == head and pose.origin.distance_to(head.origin) > 0.8, "never move the eye")
	for offset: float in [-0.032, 0.032, 0.15]:
		eye.global_position = head.origin + head.basis.x * offset
		reader.global_position = eye.global_position
		check(reader.validate() and panel.global_transform == pose, "stable in the room for either eye and after a lean")
	ray.direction = ray.origin.direction_to(pose.origin)
	reader.aim(ray)
	check(reader.panel_uv.is_equal_approx(Vector2(0.5, 0.5)), "aim in panel coordinates: %s" % reader.panel_uv)
	ray.pressed = false
	reader.aim(ray)
	ray.pressed = true
	reader.aim(ray)
	check(not reader.focus_intent(), "no click or new intent through the panel")
	reader.zoom(4)
	check(view.monitor.window.size.y < rows, "zoom into the same fixed grid")
	var before := view.monitor.window.position
	reader.scroll(Vector2i(7, -6))
	var scrolled := view.monitor.window.position
	check(scrolled == before + Vector2i(7, -6), "local pan")
	for seq in range(2, 27):
		office.peer.received.emit({"type":"desk.terminal.rows", "agent_key":"a", "seq":seq, "cols":160,
			"rows":[{"index":80,"runs":[[8, "revision %d" % seq]]}], "cursor":{"visible":true, "x":16, "y":94}})
	check(" ".join(view.row_data(80).tx_s) == "revision 26" and view.monitor.window.position == scrolled,
		"live patch, pinned crop")
	reader.scroll(Vector2i(0, -scrolled.y - 2))
	var request: Dictionary = office.peer.frames.back()
	var lines: int = request.get("lines", 0)
	check(lines == 2, "only overflow beyond the retained grid goes to history")
	reader.scroll(Vector2i(0, view.grid_size.y - view.monitor.window.size.y + 1))
	request = office.peer.frames.back()
	lines = request.get("lines", 0)
	check(lines == -1, "overflow down moves toward live output")
	reader.follow()
	check(view.monitor.window.has_point(Vector2i(16, 94)) and view.size == pixels and view.grid_fixed, "resume caret without resize")
	reader.enlarge(false)
	check(not panel.visible and reader.validate(), "return to monitor")
	reader.enlarge(true)
	office.peer.received.emit({"type":"desk.terminal.status", "agent_key":"a", "message":"Terminal changed"})
	check(not panel.visible and not panel.material_override and surface.material_override == idle, "same-key replacement blanks immediately")
	check(_events() == ["a", "terminal.scroll", "terminal.scroll", "terminal.scroll", null],
		"only overflow and follow, no resize, click, grant or input")
	view.high_contrast = contrast
	office._teardown()
