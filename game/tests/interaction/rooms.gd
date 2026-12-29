extends "res://tests/interaction/gaze.gd"

var roster := {}
var session: SessionState


func _snapshot(machine := "Sky") -> void:
	session.mirror.apply({"type":"world.snapshot", "rev":session.mirror.rev + 1,
		"machines":{"m":{"name":machine, "drive":true}}, "agents":roster.duplicate(true)})


func _aim_at(node: Node3D) -> void:
	controls.walk.eye.look_at(node.global_position)
	controls.advance(.016)


func _jump_alert() -> void:
	_press(KEY_E, JOY_BUTTON_Y, true)


func _select(key: String) -> void:
	controls.pointer.select(null)
	for i in controls.pointer.targets.size():
		_press(KEY_TAB, JOY_BUTTON_RIGHT_SHOULDER)
		if controls.pointer.current.key == key:
			return
	assert(false, "missing target: " + key)


func _interrupt_visits(card: Card) -> void:
	session.comfort.change("reduce_motion", false)
	var start := controls.walk.body.global_position
	for reason: String in ["escape", "settings", "card", "blur", "remap", "blocked", "replace", "stale", "disconnect", "reconnect"]:
		_select("lead00")
		var target := controls.pointer.current
		var approach := target.approach
		_press(KEY_E, JOY_BUTTON_A)
		assert(controls._fade.visible and not controls.walk.moving, "Tab+E starts fade: " + reason)
		controls.advance(.1)
		match reason:
			"escape":
				_cursor(true, "E · Studio lead00") # Don't switch the prompt to gaze during fade-out.
				_press(KEY_ESCAPE, JOY_BUTTON_B)
			"settings":
				_click(Vector2.ZERO, MOUSE_BUTTON_MIDDLE)
				assert(card.visible)
				card.hide()
			"card":
				card.show()
				card.hide()
			"blur":
				controls.notification(MainLoop.NOTIFICATION_APPLICATION_FOCUS_OUT)
				controls.notification(MainLoop.NOTIFICATION_APPLICATION_FOCUS_IN)
			"remap":
				assert(session.comfort.remap("interact", KEY_F))
				assert(session.comfort.remap("interact", KEY_E))
			"blocked": target.approach = target.desk.global_position
			"replace":
				roster.lead00.terminalId = "another"
				_snapshot()
			"stale": session.mirror.needs_snapshot = true
			"disconnect": peer.state = Peer.State.STOPPED
			"reconnect": peer.receive({"v":1, "type":"link.state", "state":"reconnecting"})
		controls.advance(.6)
		assert(not card.visible and controls.walk.standing and not controls.walk.moving and not controls._fade.visible, reason)
		assert(controls.walk.body.global_position == start and peer.frames.is_empty(), reason)
		assert(not controls._tab_selected() and not controls.pointer.active and session.focused_agent_key.is_empty(), reason)
		target.approach = approach
		peer.state = Peer.State.READY
		peer.host_state = "connected"
		_snapshot()
	session.comfort.change("reduce_motion", true)


func _interrupt_gaze_visits(card: Card, binder: Desktop.Binder) -> void:
	session.comfort.change("reduce_motion", false)
	var saved_body := controls.walk.body.global_position
	var saved_rot := controls.walk.eye.rotation
	var stand := Vector3(3.0, 0, -2.5) # Close enough to hit lead00 and its scout miniature by gaze.
	controls.walk.body.global_position = stand
	for reason: String in ["escape", "settings", "card", "blur", "remap", "blocked", "replace", "parent", "stale", "disconnect", "reconnect"]:
		controls.pointer.select(null)
		controls._aim = null
		var node: Node3D = binder.stations[0].team.targets()["scout"] if reason == "parent" \
			else binder.desk_for_agent("lead00").get_node("monitor_surface") as Node3D
		_aim_at(node)
		var target := controls._action_target()
		assert(target != null and target.key == ("scout" if reason == "parent" else "lead00"), "gaze hits " + reason)
		var approach := target.approach
		_press(KEY_E, JOY_BUTTON_A)
		assert(controls._fade.visible and not controls.walk.moving, "gazed E starts fade: " + reason)
		controls.advance(.1)
		match reason:
			"escape":
				_cursor(true)
				_press(KEY_ESCAPE, JOY_BUTTON_B)
			"settings":
				_click(Vector2.ZERO, MOUSE_BUTTON_MIDDLE)
				assert(card.visible)
				card.hide()
			"card":
				card.show()
				card.hide()
			"blur":
				controls.notification(MainLoop.NOTIFICATION_APPLICATION_FOCUS_OUT)
				controls.notification(MainLoop.NOTIFICATION_APPLICATION_FOCUS_IN)
			"remap":
				assert(session.comfort.remap("interact", KEY_F))
				assert(session.comfort.remap("interact", KEY_E))
			"blocked": target.approach = target.desk.global_position
			"replace":
				roster.lead00.terminalId = "gaze_another"
				_snapshot()
			"parent":
				roster.lead00.paneId = "gaze_moved"
				_snapshot()
			"stale": session.mirror.needs_snapshot = true
			"disconnect": peer.state = Peer.State.STOPPED
			"reconnect": peer.receive({"v":1, "type":"link.state", "state":"reconnecting"})
		controls.advance(.6)
		assert(not card.visible and controls.walk.standing and not controls.walk.moving and not controls._fade.visible, "gaze " + reason)
		assert(controls.walk.body.global_position == stand and peer.frames.is_empty(), "gaze " + reason)
		assert(not controls.pointer.active and session.focused_agent_key.is_empty(), "gaze " + reason)
		target.approach = approach
		peer.state = Peer.State.READY
		peer.host_state = "connected"
		_snapshot()
	controls.walk.body.global_position = saved_body
	controls.walk.eye.rotation = saved_rot
	session.comfort.change("reduce_motion", true)


# Somewhere across the room, turned away and looking down.
func _wander() -> Array[Transform3D]:
	controls.walk.body.global_position = Vector3(3.0, 0, -2.5)
	controls.walk.eye.rotation = Vector3(-0.4, 1.1, 0)
	return [controls.walk.body.global_transform, controls.walk.eye.global_transform]


# A floor change stands the player at the lift entrance, facing into the room.
func _assert_arrival(label: String) -> void:
	var walk := controls.walk
	var anchor := (controls.get_parent() as Node3D).get_node("arrival") as Node3D
	assert(walk.standing and walk.body.global_transform.is_equal_approx(anchor.global_transform), label)
	assert(walk.eye.transform.is_equal_approx(Transform3D(Basis.IDENTITY, walk.STAND)) and walk.eye.fov == walk.fov, label)


func _interrupt_rides(binder: Desktop.Binder, card: Card, chimes: Array[String]) -> void:
	var occupant: Dictionary = roster.lead12
	var pose := _wander()
	for reason: String in ["same", "escape", "settings", "blur", "removed", "reassigned", "stale"]:
		controls.picker.open(1, binder.floors, false)
		if reason != "same":
			_press(KEY_DOWN, JOY_BUTTON_DPAD_DOWN)
		_press(KEY_ENTER, JOY_BUTTON_A)
		controls.advance(.2)
		if reason == "same":
			assert(not controls._ride.visible and "[Lift doors" not in controls.feedback._caption.text)
		match reason:
			"escape": _press(KEY_ESCAPE, JOY_BUTTON_B)
			"settings":
				_click(Vector2.ZERO, MOUSE_BUTTON_MIDDLE)
				assert(card.visible)
				card.hide()
			"blur":
				controls.notification(MainLoop.NOTIFICATION_APPLICATION_FOCUS_OUT)
				controls.notification(MainLoop.NOTIFICATION_APPLICATION_FOCUS_IN)
			"removed":
				roster.erase("lead12")
				_snapshot()
				assert(binder.floors.size() == 1)
			"reassigned":
				roster.lead12.machineId = "replacement"
				_snapshot()
				assert(binder.seating.floor_machine(2) == "replacement")
			"stale": session.mirror.needs_snapshot = true
		controls.advance(3)
		controls.advance(1)
		assert(binder.current_floor == 1 and chimes.is_empty() and not card.visible, reason)
		assert([controls.walk.body.global_transform, controls.walk.eye.global_transform] == pose, "pose kept: " + reason)
		roster.lead12 = occupant.duplicate()
		_snapshot()
	controls.picker.open(1, binder.floors, false)
	_press(KEY_DOWN, JOY_BUTTON_DPAD_DOWN)
	_press(KEY_ENTER, JOY_BUTTON_A)
	controls.advance(3)
	_cursor(false) # A stall must still paint the covered frame.
	_press(KEY_ESCAPE, JOY_BUTTON_B)
	controls.advance(2)
	assert(not card.visible and binder.current_floor == 2 and chimes.size() == 1, "no rollback or replay")
	_assert_arrival("a stalled ride still lands at the lift")
	binder.travel(1)
	chimes.clear()


func _ride_lift(binder: Desktop.Binder, card: Card) -> void:
	var chimes: Array[String] = []
	controls.audio.cue_played.connect(func(stem: String, text: String) -> void:
		if stem == "lift_chime":
			chimes.append(text))
	session.comfort.change("reduce_motion", false)
	_interrupt_rides(binder, card, chimes)
	var pose := _wander()
	controls.picker.open(1, binder.floors, false)
	_press(KEY_DOWN, JOY_BUTTON_DPAD_DOWN)
	_press(KEY_ENTER, JOY_BUTTON_A)
	controls.advance(.32)
	assert(binder.current_floor == 1 and chimes.is_empty(), "wait for closed doors")
	assert([controls.walk.body.global_transform, controls.walk.eye.global_transform] == pose, "pose held while doors close")
	_cursor(false)
	var player := _door_foley()
	var sliding := player.stream if player else null
	_motion(Vector2(50, 30))
	_press(KEY_TAB, JOY_BUTTON_RIGHT_SHOULDER)
	_press(KEY_E, JOY_BUTTON_A)
	_snapshot("Orchard")
	controls.advance(.18)
	assert(binder.current_floor == 2 and chimes == ["[Lift chime]"])
	_assert_arrival("arrive behind closed doors")
	assert("Floor 02 · Orchard" in controls.feedback._caption.text)
	if player:
		assert(player.stream and player.stream != sliding, "latch on contact")
	controls.advance(.4)
	if player:
		assert(player.stream == sliding, "slide again on reveal")
	_cursor(false)
	_press(KEY_TAB, JOY_BUTTON_RIGHT_SHOULDER)
	assert(not controls.pointer.current and peer.frames.is_empty())
	controls.advance(.35)
	_assert_arrival("doors open on the lift entrance")
	assert(chimes.size() == 1)
	session.comfort.change("reduce_motion", true)
	controls.feedback._caption.text = ""
	_wander()
	controls.picker.open(2, binder.floors, true)
	_press(KEY_UP, JOY_BUTTON_DPAD_UP)
	_press(KEY_ENTER, JOY_BUTTON_A)
	assert(binder.current_floor == 1 and chimes.size() == 2, "immediate reduced motion arrival")
	_assert_arrival("immediate reduced motion arrival")
	assert(not controls._ride.visible and "[Lift doors" not in controls.feedback._caption.text)


func _door_foley() -> AudioStreamPlayer:
	var players := controls._ride.find_children("*", "AudioStreamPlayer", true, false)
	assert(players.size() == 1 and "[Lift doors sliding]" in controls.feedback._caption.text)
	var player := players[0] as AudioStreamPlayer
	var slide := player.stream as AudioStreamWAV
	assert(player.bus == &"Foley" and slide.stereo and is_equal_approx(slide.get_length(), .4))
	var pcm := slide.data
	var peak := 0
	var stereo := false
	for i in range(0, pcm.size(), 4):
		var left := pcm.decode_s16(i)
		peak = maxi(peak, absi(left))
		stereo = stereo or left != pcm.decode_s16(i + 2)
	assert(stereo and peak > 0 and peak < 32767, "distinct, unclipped channels")
	return player


func _patch_agents(changes: Dictionary) -> void:
	var ops := []
	for key: String in changes:
		var current: Dictionary = roster[key]
		var extra: Dictionary = changes[key]
		var next := current.merged(extra, true)
		roster[key] = next
		ops.append({"op":"put", "collection":"agents", "key":key, "value":next.duplicate(true)})
	peer.receive({"v":1, "type":"world.patch", "baseRev":session.mirror.rev, "rev":session.mirror.rev + 1, "ops":ops})


func _assert_jump(key: String, expect_seen := false) -> void:
	var walk := controls.walk
	var target := controls._people[key]
	assert(walk.standing and not walk.seated and not walk.moving and session.focused_agent_key.is_empty(), key)
	assert(walk.body.global_position.is_equal_approx(target.approach) and walk.eye.fov == walk.fov, key)
	assert(not controls._goal and not controls._aim and not controls.pointer.current and not controls.pointer.active, key)
	var ray := Desktop.Pointer.GamepadPointer.ray(walk.eye)
	assert(ray.is_equal_approx(walk.eye.global_position.direction_to(target.bounds.get_center())), key)
	assert(controls._voice_key(controls._hit(ray)) == key, "talk and replay target " + key)
	var saw := peer.frames.any(func(f: Dictionary) -> bool: return f.get("type") == "seen.share" and f.get("agent_key") == key)
	assert(saw == expect_seen, key)
	assert(not peer.frames.any(func(f: Dictionary) -> bool:
		return f.get("type") == "terminal.begin" or (f.get("type") == "focus.set" and f.get("agent_key") != null)), key)


func _jump_alerts(binder: Desktop.Binder) -> void:
	var eye := controls.walk.eye
	var origin_body := controls.walk.body.global_position
	var origin_eye := eye.rotation
	peer.host_state = "connected"
	peer.receive({"v":1, "type":"world.snapshot", "rev":session.mirror.rev + 1,
		"machines":{"m":{"name":"Sky", "drive":true}}, "agents":roster.duplicate(true)})
	peer.receive({"v":1, "type":"link.state", "state":"connected"})
	# Patch a floor-1 lead to unseen done and verify the arrow, desk cue and alert jump.
	_patch_agents({"lead08":{"attention":"done", "finish":{"epoch":"e", "id":1}, "finishSeen":false}})
	var card_node := controls.notice.get_node("Card") as Control
	var badge_node := controls.notice.get_node("Badge") as Control
	assert(controls.notice.visible and card_node.visible, "toast appears on live finish")
	var desk08 := binder.desk_for_agent("lead08")
	assert(desk08 != null and binder.stations[8].cues.finished, "steady finished cue active on desk")
	eye.look_at(eye.global_position * 2.0 - desk08.to_global(Vector3(0, 1.35, 0)))
	controls.advance(0.016)
	assert(controls.indicator.visible and controls.indicator.target_key == "lead08", "offscreen arrow points to unread desk")
	eye.look_at(desk08.to_global(Vector3(0, 1.35, 0)))
	controls.advance(0.016)
	assert(not controls.indicator.visible, "arrow hides when unread desk is in view")
	eye.look_at(eye.global_position * 2.0 - desk08.to_global(Vector3(0, 1.35, 0)))
	controls.advance(0.016)
	assert(controls.indicator.visible, "arrow returns when looking away again")
	peer.frames.clear()
	_press(KEY_G, JOY_BUTTON_INVALID)
	controls.advance(0.016)
	assert(not controls.walk.seated, "plain G no longer jumps")
	_jump_alert()
	controls.advance(0.016)
	_assert_jump("lead08", true)
	_cursor(true)
	assert(not controls.indicator.visible and peer.frames.size() == 1 and peer.frames[0].get("type") == "seen.share",
		"jump faces the finished desk and shares a seen receipt without taking control")
	_press(KEY_E, JOY_BUTTON_A)
	assert(controls.walk.seated and session.focused_agent_key == "lead08", "E immediately seats at the gazed agent")
	# While seated with terminal control, typing 'g' or 'e' must go to the terminal, never jump away.
	peer.received.emit({"type":"terminal.state", "agent_key":"lead08", "ready":true, "input_id":"g-grant"})
	# An alert for the agent whose TUI is already focused must not pop a toast.
	_patch_agents({"lead08":{"needsYou":true, "attention":"blocked"}})
	assert(not card_node.visible, "same-agent alert stays silent while seated")
	_patch_agents({"lead08":{"needsYou":false, "attention":"done", "finish":{"epoch":"e", "id":1}, "finishSeen":true}})
	_patch_agents({"lead12":{"needsYou":true, "attention":"blocked"}})
	assert(card_node.visible, "toast appears for floor-2 request while seated")
	for pair: Array in [[KEY_G, 103, "g"], [KEY_E, 101, "e"]]:
		var typed := InputEventKey.new()
		typed.keycode = pair[0]
		typed.unicode = pair[1]
		typed.pressed = true
		root.push_input(typed)
		typed.pressed = false
		root.push_input(typed)
		assert(binder.current_floor == 1 and session.focused_agent_key == "lead08" and peer.frames[-1].get("text") == pair[2],
			"typing %s in terminal stays at desk" % pair[2])
	# Ctrl+Shift+E while seated in a live TUI leaves the desk and jumps across floors to lead12.
	peer.frames.clear()
	_jump_alert()
	assert(binder.current_floor == 2, "Ctrl+Shift+E while seated jumps across floors")
	_assert_jump("lead12")
	_press(KEY_ENTER, JOY_BUTTON_A)
	_finish()
	assert(controls.walk.seated and session.focused_agent_key == "lead12", "Enter immediately visits the gazed agent")
	# Let a floor-1 approval toast fade into the persistent corner badge, then click it to jump back.
	_patch_agents({"lead08":{"finishSeen":true}, "lead00":{"pendingPrompt":true, "needsYou":true, "attention":"approval"}})
	controls.notice.advance(controls.notice.HOLD)
	assert(not card_node.visible and badge_node.visible, "badge persists after toast expires")
	peer.frames.clear()
	_click(badge_node.get_rect().get_center(), MOUSE_BUTTON_LEFT)
	assert(binder.current_floor == 1, "clicking badge jumps across floors to highest-priority approval")
	_assert_jump("lead00")
	# Interrupting an animated cross-floor jump during fade-out keeps floor 1 and sends no focus frames.
	_patch_agents({"lead00":{"pendingPrompt":false, "needsYou":false, "attention":"working"}})
	session.comfort.change("reduce_motion", false)
	peer.frames.clear()
	_jump_alert()
	controls.advance(0.1)
	assert(binder.current_floor == 1 and not controls.walk.seated and peer.frames.is_empty(),
		"cross-floor jump waits for fade cover")
	_press(KEY_ESCAPE, JOY_BUTTON_B)
	controls.advance(0.6)
	assert(binder.current_floor == 1 and controls.walk.standing and peer.frames.is_empty(),
		"cancelled cross-floor jump stays on floor 1")
	_patch_agents({"lead12":{"pendingPrompt":true, "attention":"approval"}})
	assert(card_node.visible)
	_click(card_node.get_rect().get_center(), MOUSE_BUTTON_LEFT)
	controls.advance(0.22)
	assert(binder.current_floor == 2 and controls._fade.visible and peer.frames.is_empty(), "toast jumps under cover")
	_assert_jump("lead12")
	controls.advance(0.4)
	_cursor(true)
	var facing := eye.rotation
	_motion(Vector2(50, 30))
	assert(eye.rotation != facing, "mouse look resumes after reveal")
	# Restore clean floor-1 state for subsequent room tests.
	session.comfort.change("reduce_motion", true)
	binder.travel(1)
	controls.walk.body.global_position = origin_body
	eye.rotation = origin_eye
	for key: String in ["lead00", "lead08", "lead12"]:
		var row: Dictionary = roster[key]
		row.erase("attention")
		row.erase("finish")
		row.erase("finishSeen")
		row.erase("needsYou")
		row.erase("pendingPrompt")
	_snapshot()
	peer.frames.clear()


func _visit_menus(card: Card) -> void:
	assert(session.comfort.remap("interact", KEY_F))
	controls.pointer.select(null)
	controls._aim = null
	var start := controls.walk.body.global_position
	for target: Desktop.Target in [controls._panel, controls._lift_panel, controls._rows]:
		controls.walk.body.global_position = Vector3(0.0, 0.0, 2.0)
		controls.walk.eye.look_at(target.bounds.get_center())
		controls.advance(0.016)
		assert(controls._action_target() == target)
		_press(KEY_E, JOY_BUTTON_A)
		assert(not controls.walk.moving and not controls.pointer.active and not card.visible)
		_press(KEY_F, JOY_BUTTON_A)
		assert(controls.walk.body.global_position.is_equal_approx(target.approach))
		assert(card.visible == (target == controls._panel) and controls.picker.visible == (target == controls._lift_panel))
		_cursor(false)
		_press(KEY_ESCAPE, JOY_BUTTON_B)
		assert(not card.visible and not controls.pointer.active and not controls.picker.visible and peer.frames.is_empty())
	controls.walk.body.global_position = start
	assert(session.comfort.remap("interact", KEY_E))


func _visit_carrel(desk: Node3D) -> void:
	var walk := controls.walk
	var eye := walk.eye
	var seat := desk.get_node("focus_camera") as Camera3D
	_select("lead00")
	_press(KEY_ENTER, JOY_BUTTON_A)
	_finish()
	assert(walk.seated)
	session.comfort.change("reduce_motion", false)
	_stand()
	peer.frames.clear()
	var start := walk.body.global_position
	_select("lead08") # Jump before the first turn, while leaving another desk.
	var target := controls.pointer.current
	_press(KEY_E, JOY_BUTTON_A)
	controls.advance(.1)
	assert(controls._fade.visible and not walk.moving and walk.body.global_position == start and peer.frames.is_empty())
	controls.advance(.12)
	_assert_jump("lead08")
	controls.advance(.28)
	_cursor(true)

	# With the selection cleared, E at the same carrel sits and opens the terminal.
	start = walk.body.global_position
	var held := InputEventKey.new()
	held.keycode = KEY_E
	held.unicode = 101
	held.pressed = true
	root.push_input(held)
	controls.advance(.1)
	assert(not walk.moving and walk.body.global_position == start and peer.frames.is_empty(), "no flight or early focus")
	held.echo = true
	root.push_input(held)
	controls.advance(.12)
	assert(walk.seated and walk.body.global_position.is_equal_approx(target.approach))
	assert(eye.global_transform.is_equal_approx(seat.global_transform) and eye.fov == seat.fov)
	assert(session.focused_agent_key == "lead08" and controls.pointer.active == target)
	assert(peer.frames.size() == 3 and peer.frames[0].type == "focus.set"
		and peer.frames[1].type == "terminal.begin" and peer.frames[2].type == "terminal.resize")
	assert(str(peer.frames[1].get("cols")) == str(peer.frames[2].cols)
		and str(peer.frames[1].get("rows")) == str(peer.frames[2].rows))
	peer.received.emit({"type":"terminal.state", "agent_key":"lead08", "ready":true, "input_id":"grant"})
	root.push_input(held)
	_press(KEY_ENTER, JOY_BUTTON_A)
	controls.advance(.28)
	_cursor(false)
	root.push_input(held)
	held.echo = false
	held.pressed = false
	root.push_input(held)
	assert(peer.frames.size() == 3, "no repeats or input under cover")
	held.pressed = true
	root.push_input(held)
	held.pressed = false
	root.push_input(held)
	assert(peer.frames.size() == 4 and peer.frames[-1].text == "e", "fresh input after reveal")
	_stand()
	controls.advance(.65)
	assert(walk.standing and eye.position.is_equal_approx(walk.STAND) and eye.fov == walk.fov)
	assert((-eye.global_basis.z).is_equal_approx(eye.global_position.direction_to(target.bounds.get_center())))
	session.comfort.change("reduce_motion", true)
	peer.frames.clear()


func _run() -> void:
	root.size = Vector2i(320, 220)
	session = root.get_node("Session") as SessionState
	peer.mirror = session.mirror
	peer.state = Peer.State.READY
	session.link = peer
	peer.received.connect(session._terminal_frame)
	session.comfort.change("reduce_motion", true)
	var loader := Loader.new()
	root.add_child(loader)
	var card := Card.new()
	card.hide()
	root.add_child(card)
	loader.switch_to(&"meridian")
	var binder := loader.binder
	controls = Desktop.new()
	loader.world.add_child(controls)
	controls.setup(loader.world, loader.user, card, binder)
	controls.set_physics_process(false)
	for i in 13:
		var key := "lead%02d" % i
		roster[key] = {"key":key, "label":"Studio " + key, "machineId":"m", "workspaceId":str(i >> 2),
			"workspaceLabel":"Garden %d" % (i >> 2), "paneId":key, "terminalId":key, "agentKind":"pi", "freshness":"live"}
	for i in 4:
		var key := "mini%d" % i
		var parent: Dictionary = roster.lead08
		roster[key] = parent.merged({"key":key, "label":"Studio " + key, "parentKey":"lead08", "helper":true,
			"attention":"done", "finish":{"turn":1}}, true)
	roster.scout = {"key":"scout", "machineId":"m", "helper":true, "parentKey":"lead00",
		"agentKind":"pi", "label":"Terminal", "freshness":"live"}
	_snapshot()
	for frame in 6:
		await physics_frame
		await process_frame
	for tick in 240:
		controls.advance(1.0 / 60)
	var eye := controls.walk.eye
	var first := controls.feedback._caption.text
	assert("Sky" in first and "Floor 01" in first, first)
	var panel := loader.world.get_node("lift_panel") as Node3D
	_interrupt_visits(card)
	_interrupt_gaze_visits(card, binder)
	_ride_lift(binder, card)
	_jump_alerts(binder)
	_select("lead01")
	controls.advance(.016)
	assert(eye.global_position.distance_to(controls.pointer.current.bounds.get_center()) > 8)
	_cursor(true, "E · Studio lead01")
	_press(KEY_ENTER, JOY_BUTTON_A)
	assert(controls.walk.moving and controls._goal.key == "lead01")
	_press(KEY_ESCAPE, JOY_BUTTON_B)
	_patch_agents({"lead01":{"attention":"done", "finish":{"epoch":"e", "id":1}, "finishSeen":false}})
	_select("lead01")
	_press(KEY_E, JOY_BUTTON_A)
	assert(not controls._fade.visible, "reduced motion skips the jump animation")
	_assert_jump("lead01", true)
	assert(peer.frames.size() == 1 and peer.frames[0].finish == roster.lead01.finish,
		"Tab+E shares the finish receipt without requesting terminal control")
	_patch_agents({"lead01":{"finishSeen":true}})
	peer.frames.clear()
	# Once walking, E cancels the walk and fade-travels to the gazed target.
	# Start in front of the lift to keep its panel in view during the walk.
	controls.walk.body.global_position = Vector3(0.0, 0.0, 2.0)
	session.comfort.change("reduce_motion", false)
	_select("lead01")
	_press(KEY_ENTER, JOY_BUTTON_A)
	assert(controls.walk.moving and not controls._fade.visible)
	controls.advance(0.1)
	_motion(Vector2.ONE)
	# Track the panel as the player moves until the prompt appears.
	for _frame in 12:
		_aim_at(panel)
	_cursor(true, "E · Choose floor")
	roster.erase("scout")
	_press(KEY_E, JOY_BUTTON_A)
	assert(not controls.walk.moving and controls._fade.visible, "gazed E while walking cancels walk and starts fade")
	_finish()
	session.comfort.change("reduce_motion", true)
	assert(controls.picker.visible and controls.picker._floors[1].rooms[0] == "Garden 3")
	_press(KEY_DOWN, JOY_BUTTON_DPAD_DOWN)
	_snapshot("Orchard")
	assert(controls.picker._floors[1].machine == "Orchard" and controls.picker._current == 1)
	_press(KEY_ENTER, JOY_BUTTON_A)
	assert(binder.current_floor == 2 and controls.pointer.targets[0].key == "lead12")
	var arrival := controls.feedback._caption.text
	assert("Orchard" in arrival and "Floor 02" in arrival, arrival)
	assert(not controls.audio.desk_for_agent.call("lead08"))
	_aim_at(panel)
	_press(KEY_E, JOY_BUTTON_A)
	_finish()
	roster.erase("lead12")
	_snapshot()
	assert(controls.picker._selected == 1 and binder.current_floor == 1)
	_press(KEY_ENTER, JOY_BUTTON_A)
	assert(not controls.picker.visible)
	var desk := binder.desk_for_agent("lead08")
	var before_walls := controls.walk.body.global_position
	# From the salon, only the opaque library partition stands between the eye and lead08.
	controls.walk.body.global_position = Vector3(-15.0, 0, -3.65)
	_aim_at(desk.get_node("monitor_surface") as Node3D)
	assert(controls._action_target() == null, "no gaze through the library partition")
	_press(KEY_E, JOY_BUTTON_A)
	assert(not controls.walk.moving and not controls.walk.seated, "no gaze through the library partition")
	# Glass studio returns and entrance sidelights allow gaze hits and gazed-E fade travel.
	var glass_checks := [
		[Vector3(-1.5, 0, -1.0), "lead04"], # east glass return
		[Vector3(-15.0, 0, -3.65), "lead05"], # west glass return
		[Vector3(-5.4, 0, 4.8), "lead06"], # east studio entrance glass
		[Vector3(-9.6, 0, 4.8), "lead07"], # west studio entrance glass
	]
	for entry: Array in glass_checks:
		controls.walk.body.global_position = entry[0]
		var target_key: String = entry[1]
		var studio_desk := binder.desk_for_agent(target_key)
		_aim_at(studio_desk.get_node("monitor_surface") as Node3D)
		var hit := controls._action_target()
		assert(hit != null and hit.key == target_key, "gaze hits " + target_key + " through glass")
	# Gazed E through glass quick-travels with fade, while Enter through glass walks.
	session.comfort.change("reduce_motion", false)
	controls.walk.body.global_position = Vector3(-1.5, 0, -1.0)
	_aim_at(binder.desk_for_agent("lead04").get_node("monitor_surface") as Node3D)
	_dwell()
	_cursor(true)
	controls.advance(0.40)
	_cursor(true, "E · Studio lead04")
	_press(KEY_E, JOY_BUTTON_A)
	assert(controls._fade.visible and not controls.walk.moving, "gazed E through glass fades")
	_finish()
	assert(controls.walk.seated and session.focused_agent_key == "lead04", "gazed E through glass seats at lead04")
	_stand()
	for tick in 60:
		controls.advance(1.0 / 60)
	controls.walk.body.global_position = Vector3(-5.4, 0, 4.8)
	_aim_at(binder.desk_for_agent("lead06").get_node("monitor_surface") as Node3D)
	_press(KEY_ENTER, JOY_BUTTON_A)
	assert(controls.walk.moving and not controls._fade.visible, "Enter through glass walks")
	_press(KEY_ESCAPE, JOY_BUTTON_B)
	session.comfort.change("reduce_motion", true)
	peer.frames.clear()
	controls.walk.body.global_position = before_walls
	_select("lead08")
	_press(KEY_ENTER, JOY_BUTTON_A)
	_finish()
	assert(session.focused_agent_key == "lead08" and eye.global_transform.is_equal_approx((desk.get_node("focus_camera") as Camera3D).global_transform))
	assert(peer.frames.size() >= 2 and peer.frames[-2].type == "terminal.begin" and peer.frames[-1].type == "terminal.resize")
	peer.received.emit({"type":"terminal.state", "agent_key":"lead08", "ready":true, "input_id":"grant"})
	roster.lead08.terminalId = "changed"
	_snapshot()
	assert(not controls.walk.seated and session.focused_agent_key.is_empty() and controls.terminal._id.is_empty())
	peer.frames.clear()
	_visit_menus(card)
	_visit_carrel(desk)
	var team := binder.stations[8].team
	var parent_surface := desk.get_node("monitor_surface") as MeshInstance3D
	var idle := parent_surface.material_override
	var adjacent := binder.stations[9].desk.get_node("monitor_surface") as MeshInstance3D
	var other_idle := adjacent.material_override
	controls.pointer.select(null)
	for _i in controls.pointer.targets.size():
		_press(KEY_TAB, JOY_BUTTON_RIGHT_SHOULDER)
		assert(not controls.pointer.current.miniature and not controls.pointer.current.cycle_team.is_valid(),
			"Tab skips helper miniatures and +N badges")
	_motion(Vector2.ONE)
	_aim_at(team.targets()["+N"])
	_dwell()
	_cursor(true, "E · Cycle helpers")
	_press(KEY_E, JOY_BUTTON_A)
	assert(team.targets().has("mini3") and controls.walk.standing and peer.frames.is_empty())
	_press(KEY_E, JOY_BUTTON_A)
	assert(team.targets().has("mini0") and not controls.walk.moving and not controls._fade.visible)
	_press(KEY_E, JOY_BUTTON_A)
	_aim_at(team.targets().mini3)
	_dwell()
	_cursor(true, "E · Studio mini3")
	_press(KEY_ENTER, JOY_BUTTON_A)
	assert(controls.walk.moving and not controls._fade.visible)
	roster.mini3.parentKey = "lead09"
	_snapshot()
	assert(not controls.walk.moving and not controls.pointer.current and peer.frames.is_empty())
	_aim_at(team.targets().mini0)
	_click(eye.unproject_position(team.targets().mini0.global_position), MOUSE_BUTTON_LEFT)
	_finish()
	assert(session.focused_agent_key == "mini0" and controls.walk.seated)
	var grid := {"v":1, "type":"desk.terminal.grid", "seq":1, "agent_key":"lead08", "cols":1, "rows":1,
		"cells":[{"text":"H", "width":1, "flags":0, "fg":null, "bg":null}]}
	peer.receive(grid)
	assert(parent_surface.material_override == idle, "a late lead grid cannot paint a helper watch")
	grid.agent_key = "mini0"
	peer.receive(grid)
	assert(parent_surface.material_override != idle and adjacent.material_override == other_idle)
	_press(KEY_ENTER, JOY_BUTTON_A)
	assert(peer.frames.size() == 3 and peer.frames[0].type == "focus.set"
		and peer.frames[1].type == "terminal.begin" and peer.frames[2].type == "terminal.resize"
		and not controls.terminal.mic.recording)
	roster.erase("mini0")
	_snapshot()
	assert(not controls.walk.seated and not controls.pointer.active and session.focused_agent_key.is_empty())
	assert(parent_surface.material_override == idle and session.terminal_view.grid_size == Vector2i.ZERO)
	# An orphan with drive metadata uses the same canonical interactive desk path.
	var orphan: Dictionary = roster.mini1
	orphan.parentKey = null
	roster = {"mini1":orphan}
	_snapshot()
	peer.frames.clear()
	assert(not binder.board.visible and binder.desk_for_agent("mini1") != null)
	_press(KEY_TAB, JOY_BUTTON_RIGHT_SHOULDER)
	assert(controls.pointer.current == null, "Tab skips orphan helpers too")
	var orphan_desk := binder.desk_for_agent("mini1")
	controls.walk.body.global_position = orphan_desk.to_global(Vector3.BACK * 2.5) * Vector3(1, 0, 1)
	_motion(Vector2.ONE)
	_aim_at(orphan_desk.get_node("monitor_surface") as Node3D)
	_dwell()
	_cursor(true, "E · Studio mini1")
	_press(KEY_ENTER, JOY_BUTTON_A)
	_finish()
	assert(session.focused_agent_key == "mini1" and peer.frames.size() == 3
		and peer.frames[0].type == "focus.set" and peer.frames[1].type == "terminal.begin"
		and peer.frames[2].type == "terminal.resize")
	peer.receive({"v":1, "type":"link.state", "state":"reconnecting"})
	assert(not controls.walk.seated and not controls.pointer.current and session.desk_agent_key.is_empty())
	controls.free()
	await create_timer(.3).timeout
	print("Lift, walls, rotated carrel, grant replacement, +N, reparent and helper observation passed")
	quit()
