extends "res://tests/case.gd"

const Office = preload("res://tests/interaction/test_office_overview.gd")
const Reader = preload("res://xr/reading/reader.gd")
const Target = preload("res://core/interaction/interactable.gd")

var office: Office
var reader: Reader
var eye: Camera3D


func _start() -> void:
	office = Office.new()
	office._office()
	# The fixture replaces the autoload's link with a recording peer.
	office.peer.received.connect(office.session._terminal_frame)
	office.peer.state_changed.connect(office.session._link_changed)
	eye = Camera3D.new()
	office.loader.world.add_child(eye)
	reader = Reader.new()
	office.loader.world.add_child(reader)
	reader.setup(office.session, office.loader.binder, eye, office.controls.pointer, office.controls.terminal)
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
