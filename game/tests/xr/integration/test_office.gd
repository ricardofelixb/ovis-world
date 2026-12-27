extends "res://tests/interaction/desktop_case.gd"

const Fake = preload("../launch.gd")
const Wire = preload("../speech/test_voice_actions.gd").AudioPeer
const Rig = preload("res://xr/rig.gd")
const Office = preload("res://xr/office.gd")

var devices: Fake.Audio
var office: Office
var app: Fake.Launch
var session: SessionState
var peer := Wire.new()
var previous: SessionState.Link
var rig: Rig
var binder: Desktop.Binder
var map: RID


func _mount() -> void:
	session = (Engine.get_main_loop() as SceneTree).root.get_node("Session") as SessionState
	previous = session.link
	session.link = peer
	peer.received.connect(session._terminal_frame)
	peer.mirror = session.mirror
	app = Fake.launch("vr-arrival")
	controls = app.desktop
	office = controls.get_node("QuestOffice") as Office
	devices = app.audio
	controls.gaze_voice.mic.stream = null
	controls.terminal.mic.stream = null
	binder = controls._binder
	rig = controls.rig
	map = _navigation_map()
	peer.state = Wire.State.READY
	peer.host_state = "connected"
	peer.voices.state = "installed"
	var agents := {}
	var machines := {}
	for key: String in ["a", "b"]:
		machines[key] = {"name":key, "state":"connected", "freshness":"live", "drive":true, "speech":true}
		agents[key] = {"key":key, "label":"Agent " + key, "machineId":key, "workspaceId":"w", "paneId":"p",
			"terminalId":"t", "agentKind":"pi", "attention":"waiting", "freshness":"live", "needsYou":true,
			"previewStamp":"one", "target":{"binding":"session"}, "capabilities":{"dictate":true, "speak":true}}
	var snapshot := {"type":"world.snapshot", "rev":session.mirror.rev + 1, "machines":machines, "agents":agents}
	session.mirror.apply(snapshot)
	peer.received.emit(snapshot)
	rig.update_view(true, true)
	controls.advance(3)
	controls.advance(2)
	rig.input_active = true
	_tick(5)


func _close() -> void:
	app.free()
	NavigationServer3D.free_rid(map)
	session.link = previous
	session.mirror.apply({"type":"world.snapshot", "rev":session.mirror.rev + 1, "machines":{}, "agents":{}})


func _tick(count := 1) -> void:
	for i in count:
		controls.advance(0.016)


func _hop(step := 1) -> void:
	var hand := rig.right if step > 0 else rig.left
	hand.grip = 1.0
	_tick()
	hand.grip = 0.0
	_tick(4)


func _aim(point: Vector3) -> void:
	rig.right.global_position = rig.eye.to_global(Vector3(0.12, -0.12, -0.12))
	rig.right.look_at(point)
	_tick()


func _press() -> void:
	rig.right.trigger = 1.0
	_tick(2)
	rig.right.trigger = 0.0
	_tick(2)


func _frames(kind: String) -> Array:
	return peer.frames.filter(func(frame: Dictionary) -> bool: return frame.type == kind)


func _watch() -> String:
	_hop()
	var key := controls._last_hop_key
	_aim(controls._people[key].bounds.get_center())
	_press()
	var runs := []
	for i in 96:
		runs.append([[0, "Status: running"]])
	peer.received.emit({"type":"desk.terminal.grid", "agent_key":key, "seq":1, "cols":160, "rows":96,
		"fixed":true, "runs":runs, "cursor":{"visible":true, "x":12, "y":91}})
	return key


func _joint(tracker: XRHandTracker, joint: XRHandTracker.HandJoint, at: Vector3) -> void:
	tracker.set_hand_joint_transform(joint, Transform3D(Basis.IDENTITY, at))
	tracker.set_hand_joint_flags(joint, XRHandTracker.HAND_JOINT_FLAG_POSITION_VALID | XRHandTracker.HAND_JOINT_FLAG_POSITION_TRACKED)


func test_tracked_hand_needs_an_open_pinch_after_switch_and_loss() -> void:
	_mount()
	_hop()
	var key := controls._last_hop_key
	var hand := XRHandTracker.new()
	hand.name = &"/user/hand_tracker/right"
	hand.hand = XRPositionalTracker.TRACKER_HAND_RIGHT
	hand.has_tracking_data = true
	hand.hand_tracking_source = XRHandTracker.HAND_TRACKING_SOURCE_UNOBSTRUCTED
	XRServer.add_tracker(hand)
	var knuckle := rig.to_local(rig.eye.to_global(Vector3(0.1, -0.2, -0.35)))
	var ray := knuckle.direction_to(rig.to_local(controls._people[key].bounds.get_center()))
	var tip := knuckle + ray * 0.06
	_joint(hand, XRHandTracker.HAND_JOINT_WRIST, knuckle - ray * 0.1)
	_joint(hand, XRHandTracker.HAND_JOINT_INDEX_FINGER_PHALANX_PROXIMAL, knuckle)
	_joint(hand, XRHandTracker.HAND_JOINT_INDEX_FINGER_TIP, tip)
	var thumb := XRHandTracker.HAND_JOINT_THUMB_TIP
	_joint(hand, thumb, tip + Vector3.RIGHT * 0.01)
	rig.sample(false)
	_tick(3)
	check(session.focused_agent_key.is_empty(), "no held pinch on handoff")
	_joint(hand, thumb, tip + Vector3.RIGHT * 0.055)
	_tick(2)
	_joint(hand, thumb, tip + Vector3.RIGHT * 0.01)
	_tick(3)
	check(session.focused_agent_key == key and _frames("terminal.begin").is_empty(), "one read-only hand selection")
	hand.set_hand_joint_flags(thumb, XRHandTracker.HAND_JOINT_FLAG_POSITION_VALID)
	_tick()
	_joint(hand, thumb, tip + Vector3.RIGHT * 0.01)
	_tick(2)
	check(session.focused_agent_key.is_empty(), "loss releases and requires fresh pinch")
	XRServer.remove_tracker(hand)
	_close()


func test_follow_sends_once_per_press_and_waits_for_neutral_after_cancel() -> void:
	_mount()
	var key := _watch()
	var follow := {"v":1, "type":"terminal.scroll", "agent_key":key, "lines":0}
	rig.left.stick_click = true
	_tick(6)
	check(_frames("terminal.scroll") == [follow], "held follow sends one reset")
	rig.left.stick_click = false
	_tick()
	rig.left.stick_click = true
	_tick(3)
	check(_frames("terminal.scroll") == [follow, follow], "release rearms follow")
	rig.right.secondary = true
	_tick()
	rig.right.secondary = false
	_press()
	check(session.focused_agent_key.is_empty(), "held click cannot reenter after B")
	rig.left.stick_click = false
	_tick()
	rig.left.stick_click = true
	_press()
	check(session.focused_agent_key == key and _frames("terminal.scroll").size() == 2, "no inherited follow on entry")
	rig.left.stick_click = false
	_tick()
	rig.left.stick_click = true
	_tick(3)
	check(_frames("terminal.scroll") == [follow, follow, follow], "fresh follow after cancellation")
	_close()


func test_trigger_reads_without_drive_then_grant_ends_on_departure() -> void:
	_mount()
	var key := _watch()
	check(session.focused_agent_key == key and _frames("terminal.begin").is_empty(), "read only")
	var crop := session.terminal_view.monitor
	var rows := crop.window.size.y
	rig.right.stick = Vector2.DOWN
	_tick(2)
	rig.right.stick = Vector2.ZERO
	_tick()
	check(crop.window.size.y < rows, "positive Y zooms in")
	rig.left.stick = Vector2.DOWN
	_tick()
	check(not crop.following, "pan crop")
	rig.left.stick = Vector2.ZERO
	rig.left.stick_click = true
	_tick()
	check(crop.following, "resume follow")
	rig.left.stick_click = false
	_tick()
	rig.left.trigger = 1.0
	_tick(2)
	check(_frames("terminal.begin").size() == 1, "one explicit request")
	rig.eye.position += Vector3.RIGHT * 12.0
	_tick()
	check(_frames("terminal.end").size() == 1 and session.focused_agent_key.is_empty(), "physical departure releases pending grant")
	peer.received.emit({"type":"terminal.state", "agent_key":key, "ready":true, "input_id":"late"})
	check(not controls.terminal.can_dictate(key), "late grant ignored")
	_close()


func test_laptop_waits_for_actor_and_lid_then_releases_drive_on_move() -> void:
	_mount()
	_opt_in()
	_hop()
	var key := controls._last_hop_key
	binder.prepare_lounge()
	var reduced := session.reduced_motion
	session.reduced_motion = false
	check(binder.move_lead(key, 14, map), "move to lounge")
	var station := binder.stations[13]
	var lid := station.desk.get_node("monitor_surface") as MeshInstance3D
	var target := controls._people[key]
	rig.eye.global_position = target.bounds.get_center() + station.desk.global_basis.z * 1.5 + Vector3.UP * 0.3
	rig.eye.look_at(target.bounds.get_center())
	_aim(target.bounds.get_center())
	_press()
	check(station.trip != null and session.focused_agent_key.is_empty(), "no focus during walk")
	for i in 1800:
		if not station.trip:
			break
		binder._process(1.0 / 30)
	_press()
	check(not lid.visible and session.focused_agent_key.is_empty(), "closed lid isn't a target")
	for i in 30:
		binder._process(1.0 / 30)
	_aim(lid.global_position)
	_press()
	check(lid.visible and session.focused_agent_key == key, "select the open laptop")
	_grant(key)
	_talk()
	check(controls.terminal.mic.recording, "live laptop grant")
	check(binder.move_lead(key, 1, map), "leave lounge")
	_release()
	check(not controls.terminal.mic.recording and session.focused_agent_key.is_empty() and peer.clips.is_empty(), "seat move aborts take")
	session.reduced_motion = reduced
	_close()


func test_grips_and_alert_use_live_covered_visits() -> void:
	_mount()
	var start := rig.global_transform
	var alert := controls.notice.next_target()
	check(not alert.is_empty() and binder.floors.size() == 2, "real cross-floor alerts")
	rig.right.stick_click = true
	_tick()
	check(controls._visit_pending() and controls.notice.next_target() == alert, "wait under cover before acknowledging")
	rig.right.stick_click = false
	rig.right.secondary = true
	_tick()
	check(not controls._visit_pending() and controls.notice.next_target() == alert and rig.global_transform == start, "back cancels placement")
	rig.right.secondary = false
	_tick(2)
	rig.right.stick_click = true
	_tick()
	rig.right.stick_click = false
	_tick(4)
	check(controls._last_hop_key == alert and controls.notice.next_target() != alert, "alert acknowledged on landing")
	var first := binder.current_floor
	_hop()
	check(first != binder.current_floor and controls._back_history == [alert], "next floor with visit history")
	_hop(-1)
	check(first == binder.current_floor and controls._last_hop_key == alert, "reverse the real tour")
	var at := rig.eye.global_position * Vector3(1, 0, 1)
	check(controls._people.has(alert) and at.is_equal_approx(controls._people[alert].approach), "live desk approach")
	check(session.focused_agent_key.is_empty(), "no implicit focus")
	_close()


func _button(label: String) -> Label3D:
	for child in rig.eye.find_children("*", "Label3D", true, false):
		var item := child as Label3D
		if item.is_visible_in_tree() and item.text.begins_with(label):
			return item
	return null


func _choose(label: String) -> void:
	var item := _button(label)
	check(item != null, "stereo choice: " + label)
	if item:
		_aim(item.global_position)
		_press()


func _menu() -> void:
	rig.left.secondary = true
	_tick(2)
	rig.left.secondary = false
	_tick(2)


func _opt_in() -> void:
	_menu()
	_choose("Allow headset mic")
	_menu()


func _talk() -> void:
	rig.right.primary = true
	_tick(2)
	_wait_for_audio()


func _wait_for_audio() -> void:
	var mic := controls.gaze_voice.mic if session.focused_agent_key.is_empty() else controls.terminal.mic
	if not mic.recording:
		return
	check(mic.external_input and not mic.playing and mic.indicator_visible(), "only the visible external mic can start")
	var deadline := Time.get_ticks_msec() + 1500
	while mic.external_input and mic.samples < 4000 and Time.get_ticks_msec() < deadline:
		OS.delay_msec(2)
		_tick()
	check(mic.samples == 4000 and mic.indicator_visible(), "PipeWire supplied all samples under the stereo indicator")


func _release() -> void:
	rig.right.primary = false
	_tick(2)
	_wait_for_stop()


func _wait_for_stop() -> void:
	var deadline := Time.get_ticks_msec() + 1500
	while (office.voice.mic_active or not devices.pipes.stopped()) and Time.get_ticks_msec() < deadline:
		OS.delay_msec(2)
		_tick()
	check(devices.pipes.stopped(), "monitor and recorder stopped")


func test_sampled_controllers_cannot_keep_recording_on_an_inactive_eye() -> void:
	_mount()
	_opt_in()
	_hop()
	var point := controls._people[controls._last_hop_key].bounds.get_center()
	_aim(point)
	var trackers: Array[XRControllerTracker] = []
	for hand: XRController3D in [rig.left, rig.right]:
		var tracker := XRControllerTracker.new()
		tracker.name = hand.tracker
		trackers.append(tracker)
		XRServer.add_tracker(tracker)
		tracker.set_pose(&"aim", hand.transform, Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)
	rig.update_view(true, true)
	_tick()
	trackers[1].set_input(&"primary", true)
	rig.update_view(true, true)
	_tick()
	check(controls.gaze_voice.mic.recording, "tracked A starts on visible controller target")
	controls.walk.eye.make_current()
	_tick()
	check(not controls.gaze_voice.mic.recording and not office.panel.visible, "inactive eye is not a visible indicator")
	rig.eye.make_current()
	rig.update_view(true, true)
	_tick(2)
	check(not controls.gaze_voice.mic.recording and peer.clips.is_empty(), "wait for neutral on restoration")
	for tracker in trackers:
		XRServer.remove_tracker(tracker)
	_close()


func test_eye_departure_and_tracking_loss_discard_takes_until_neutral() -> void:
	_mount()
	_opt_in()
	_hop()
	var key := controls._last_hop_key
	var point := controls._people[key].bounds.get_center()
	_aim(point)
	_talk()
	check(controls.gaze_voice.mic.recording, "roaming take")
	var head := rig.eye.position
	rig.eye.position += Vector3.RIGHT * 12
	_tick()
	check(not controls.gaze_voice.mic.recording, "eye left the recipient")
	rig.eye.position = head
	_release()
	_aim(point)
	_talk()
	rig.update_view(false, false)
	check(not controls.gaze_voice.mic.recording and not office.panel.visible, "tracking cancels synchronously")
	rig.update_view(true, true)
	rig.input_active = true
	rig.right.primary = true
	_tick(3)
	check(not controls.gaze_voice.mic.recording and peer.clips.is_empty(), "held A ignored")
	_release()
	_talk()
	session.mirror.agents[key].freshness = "stale"
	_tick()
	check(not controls.gaze_voice.mic.recording and peer.clips.is_empty(), "stale does not send")
	_close()


func _grant(key: String) -> void:
	rig.left.trigger = 1.0
	_tick(2)
	rig.left.trigger = 0.0
	_tick()
	peer.received.emit({"type":"terminal.state", "agent_key":key, "ready":true, "input_id":"live"})
	_tick()


func test_exit_in_comfort_releases_drive_and_works_while_reconnecting() -> void:
	for online: bool in [true, false]:
		peer = Wire.new()
		_mount()
		if online:
			_grant(_watch())
		else:
			peer.host_state = "reconnecting"
			_tick(3)
		_menu()
		_choose("Exit VR")
		check(not rig.focused and session.focused_agent_key.is_empty(), "stop input before leaving stereo")
		if online:
			check(_frames("terminal.end").size() == 1, "release the drive grant once")
		app.stop_xr()
		check(not app.get_viewport().use_xr and devices.speakers == "Desktop speakers", "restore flat controls and audio")
		_close()


func test_live_route_waits_for_stereo_and_interrupts_once_through_handoff() -> void:
	_mount()
	app.draw_frame(0)
	app.draw_frame(1)
	check(app.lines.is_empty(), "a skipped or mono draw cannot start the route")
	app.draw_frame()
	_menu()
	app.draw_frame()
	check(_button("Snap") and app.lines == ["OVIS_VR_ROUTE ready"], "comfort menu keeps the route active")
	_menu()
	_hop()
	_opt_in()
	_aim(controls._people[controls._last_hop_key].bounds.get_center())
	_talk()
	check(controls.gaze_voice.mic.recording, "live take before focus loss")
	session.input_focus_changed.emit(false)
	check(not controls.gaze_voice.mic.recording and not office.panel.visible and peer.clips.is_empty(), "cancel before the next draw")
	app.draw_frame()
	app.stop_xr()
	check(app.lines == ["OVIS_VR_ROUTE ready", "OVIS_VR_ROUTE interrupted"], "one interruption through teardown")
	check(not app.desktop.rig and app.desktop.eye.is_current(), "desktop eye restored")
	check(devices.mic == "Desktop mic" and devices.speakers == "Desktop speakers", "audio devices restored")
	check(devices.pipes.commands.size() == 2 and devices.pipes.stopped(), "handoff reaps both live children")
	_close()


func test_replay_stops_and_opening_a_menu_cancels_before_reentry() -> void:
	_mount()
	_opt_in()
	_hop()
	_aim(controls._people[controls._last_hop_key].bounds.get_center())
	rig.left.primary = true
	_tick(3)
	check(_frames("speech.replay").size() == 1 and controls.gaze_voice.reply_active(), "one replay")
	rig.left.primary = false
	_tick()
	rig.left.primary = true
	_tick()
	check(not controls.gaze_voice.reply_active(), "X stops speech")
	rig.left.primary = false
	_tick(2)
	_talk()
	check(controls.gaze_voice.mic.recording, "new recording")
	controls._card.show()
	_tick()
	check(not controls.gaze_voice.mic.recording and not office.panel.visible, "desktop modal cancels")
	controls._card.hide()
	_tick(2)
	check(not controls.gaze_voice.mic.recording, "no held restart")
	_release()
	check(not office.voice.can_send and peer.clips.is_empty(), "no pending send")
	_close()


func test_desk_grant_and_enter_are_separate_from_insertion() -> void:
	_mount()
	devices.pipes.monitor_stderr = devices.pipes.NO_PROCESS_LATENCY
	_opt_in()
	var key := _watch()
	_talk()
	_release()
	check(peer.clips.is_empty() and not controls.terminal.mic.recording, "no grant, no dictation")
	_grant(key)
	check(_button("Drive ready") != null, "show grant in headset")
	_talk()
	check(controls.terminal.mic.recording and _button("MIC") != null, "dedicated desk mic")
	_release()
	check(peer.clips.size() == 1 and _frames("terminal.key").is_empty(), "only insertion")
	check(peer.last_wav.slice(44) == "Az".repeat(4000).to_ascii_buffer(), "insert only the captured headset PCM")
	if peer.clips:
		peer.received.emit({"type":"voice.end", "clip_id":peer.clips[0], "error":""})
	_tick(2)
	check(_frames("terminal.key").is_empty(), "receipt does not submit")
	_choose("Enter")
	var keys := _frames("terminal.key")
	check(keys.size() == 1 and str(keys[0].key) == "Enter" and str(keys[0].input_id) == "live", "one explicit Enter")
	_talk()
	rig.right.secondary = true
	_tick()
	check(not controls.terminal.mic.recording and peer.clips.size() == 1 and _frames("terminal.end").size() == 1, "back releases grant and discards capture")
	_close()


func test_roaming_hold_needs_a_visible_fresh_send_and_live_audio() -> void:
	_mount()
	devices.pipes.monitor_stderr = devices.pipes.NO_PROCESS_LATENCY
	_hop()
	var key := controls._last_hop_key
	var point := controls._people[key].bounds.get_center()
	_aim(point)
	_talk()
	check(not controls.gaze_voice.mic.recording and devices.pipes.commands.is_empty(), "no process before consent")
	_release()
	_opt_in()
	check(devices.mic == "WiVRn(microphone)" and devices.speakers == "WiVRn", "select enumerated pair")
	_aim(point)
	_talk()
	check(controls.gaze_voice.mic.recording and _button("MIC") != null, "visible stereo indicator during capture")
	var scans := devices.scans
	_tick(12)
	check(devices.scans == scans, "do not rescan each frame")
	devices.mic = "Default"
	_tick()
	check(not controls.gaze_voice.mic.recording and not office.voice.permitted, "fallback revokes permission")
	_release()
	devices.inputs = ["wivrn.source"]
	devices.outputs = ["wivrn.sink"]
	_opt_in()
	_aim(point)
	_talk()
	office.panel.status.hide()
	_tick()
	check(not controls.gaze_voice.mic.recording, "a hidden stereo indicator aborts the take")
	office.panel.status.show()
	_release()
	_talk()
	rig.right.trigger = 1.0
	_release()
	check(peer.clips.is_empty() and _button("Send") != null, "held trigger never confirms")
	rig.right.trigger = 0
	_tick()
	_choose("Send")
	check(peer.clips.size() == 1 and _frames("talk.begin").size() == 1, "one remote submission")
	check(peer.last_wav.slice(44) == "Az".repeat(4000).to_ascii_buffer(), "send only the last headset take")
	_close()
	check(devices.mic == "Desktop mic" and devices.speakers == "Desktop speakers", "restore prior devices")


func test_lost_pipewire_source_cancels_desk_capture_before_release() -> void:
	_mount()
	devices.pipes.monitor_stderr = devices.pipes.NO_PROCESS_LATENCY
	_opt_in()
	_grant(_watch())
	_talk()
	var mic := controls.terminal.mic
	check(mic.recording and devices.pipes.monitor_pipe != null, "watching the headset while dictating")
	if devices.pipes.monitor_pipe:
		# The mixer still reports WiVRn. Only the graph knows the node disappeared.
		devices.pipes.monitor_pipe.store_line('[{"id":7,"info":null}]')
		var deadline := Time.get_ticks_msec() + 1500
		while mic.recording and Time.get_ticks_msec() < deadline:
			OS.delay_msec(2)
			_tick()
	check(not mic.recording and not mic.external_input and mic.samples == 0, "discard before A is released")
	_release()
	check(peer.clips.is_empty() and _frames("terminal.key").is_empty() and not _button("Enter"), "no insertion or submit after loss")
	_close()


func test_delayed_output_switch_waits_for_the_mixer_and_restores_desktop() -> void:
	_mount()
	check(devices.speakers == "WiVRn", "live setup selects headset before consent")
	devices.speakers = "Default"
	_tick(2)
	devices.delay_output = true
	_opt_in()
	check(not office.voice.permitted and devices.pipes.commands.is_empty(), "no take while output selection is pending")
	check(devices.queued_output == "WiVRn", "keep the mixer request until it applies")
	devices.speakers = devices.queued_output
	_tick()
	_opt_in()
	check(office.voice.permitted, "explicit retry after a confirmed switch")
	_close()
	check(devices.queued_output == "Desktop speakers", "restore the original output, not the new headset")


func test_headset_mic_is_explicit_and_missing_routes_are_visible() -> void:
	_mount()
	devices.inputs.remove_at(2)
	_menu()
	_choose("Allow headset mic")
	check(_button("WiVRn audio unavailable") != null, "no Default device fallback")
	_close()


func test_directory_disables_departed_floors_without_retargeting_the_ray() -> void:
	_mount()
	_menu()
	_choose("Floors")
	var item := _button("Floor 02")
	_aim(item.global_position)
	var mark := binder.seating.bookmark(1)
	var key := binder.seating.floor_machine(1)
	session.mirror.apply({"type":"world.snapshot", "rev":session.mirror.rev + 1,
		"machines":{key:session.mirror.machines[key]}, "agents":{key:session.mirror.agents[key]}})
	_tick(2)
	check(binder.floors.size() == 1 and item.text.contains("Unavailable"), "gray out the stale choice")
	_press()
	check(item.is_visible_in_tree() and binder.seating.bookmark(binder.current_floor) == mark, "no transition from a stale ray")
	_close()


func test_right_ray_controls_comfort_and_covered_floor_selection() -> void:
	_mount()
	check(_button("Lift") != null, "visible step out instructions")
	_hop()
	var at := controls._feet()
	var head := rig.eye.transform
	_menu()
	_choose("Snap")
	_choose("Seated")
	check(is_equal_approx(rig.eye.global_position.y, Rig.SEATED) and controls._feet().is_equal_approx(at) and head == rig.eye.transform, "seated calibration at current location")
	_menu()
	var before := rig.global_basis
	rig.right.stick = Vector2.RIGHT
	_tick(2)
	check(rig.global_basis.is_equal_approx(Basis(Vector3.UP, -PI / 4) * before), "45 degree snap")
	rig.right.stick = Vector2.ZERO
	_tick()
	var floor_before := binder.current_floor
	_menu()
	_choose("Floors")
	_choose("Floor %02d" % (3 - floor_before))
	_tick(3)
	check(binder.current_floor != floor_before and controls._feet().is_equal_approx(controls._arrival.global_position), "choose a live floor")
	_close()


func test_idle_lift_waits_for_intent_and_forward_steps_onto_walk() -> void:
	_mount()
	var start := rig.eye.global_position
	var at := controls._arrival.global_position
	_tick(30)
	check(start == rig.eye.global_position and start.z > at.z + 1, "no unsolicited cab exit")
	rig.left.stick.y = 1
	_tick()
	rig.left.stick.y = 0
	_tick(4)
	check(controls._feet().is_equal_approx(at), "intentional step out")
	_close()


func test_sticks_move_the_origin_only_after_neutral_on_a_live_frame() -> void:
	_mount()
	var body := controls.walk.body.global_transform
	var head := rig.eye.transform
	var start := rig.global_transform
	rig.right.stick = Vector2.RIGHT
	_tick(3)
	check(rig.global_basis.is_equal_approx(Basis(Vector3.UP, -PI / 6) * start.basis), "one right snap")
	var turned := rig.global_transform
	peer.host_state = "reconnecting"
	rig.right.stick = Vector2.ZERO
	_tick()
	peer.host_state = "connected"
	rig.right.stick = Vector2.LEFT
	_tick(3)
	check(rig.global_transform == turned, "no held action after reconnect")
	rig.right.stick = Vector2.ZERO
	_tick(2)
	rig.right.stick = Vector2.LEFT
	_tick()
	check(rig.global_transform.is_equal_approx(start), "fresh snap")
	check(controls.walk.body.global_transform == body and rig.eye.transform == head, "no desktop or tracking writes")
	_close()


func _tracked_hand(left: bool) -> XRHandTracker:
	var hand := XRHandTracker.new()
	hand.name = &"/user/hand_tracker/left" if left else &"/user/hand_tracker/right"
	hand.hand = XRPositionalTracker.TRACKER_HAND_LEFT if left else XRPositionalTracker.TRACKER_HAND_RIGHT
	hand.has_tracking_data = true
	hand.hand_tracking_source = XRHandTracker.HAND_TRACKING_SOURCE_UNOBSTRUCTED
	XRServer.add_tracker(hand)
	return hand


func _pose(hand: XRHandTracker, pinch := "", target := Vector3.INF, push := 0.0) -> void:
	var left := hand.hand == XRPositionalTracker.TRACKER_HAND_LEFT
	var at := rig.to_local(rig.eye.to_global(Vector3(-0.14 if left else 0.14, -0.2, -0.3 - push)))
	var ray := at.direction_to(rig.to_local(target)) if target.is_finite() else Vector3(0, -0.72, -1).normalized()
	var tip := at + ray * 0.06
	_joint(hand, XRHandTracker.HAND_JOINT_WRIST, at - ray * 0.1)
	_joint(hand, XRHandTracker.HAND_JOINT_INDEX_FINGER_PHALANX_PROXIMAL, at)
	_joint(hand, XRHandTracker.HAND_JOINT_THUMB_TIP, tip)
	_joint(hand, XRHandTracker.HAND_JOINT_INDEX_FINGER_TIP, tip + Vector3.RIGHT * (0.01 if pinch == "index" else 0.06))
	_joint(hand, XRHandTracker.HAND_JOINT_MIDDLE_FINGER_TIP, tip + Vector3.LEFT * (0.01 if pinch == "middle" else 0.06))
	_tick(2)


func test_hand_travel_leaves_lift_then_lands_only_on_deliberate_release() -> void:
	_mount()
	var left := _tracked_hand(true)
	rig.sample(false)
	var start := rig.global_position
	_pose(left, "index")
	_tick(10)
	_pose(left)
	_tick(4)
	check(rig.global_position == start, "held pinch on entry is inert")
	_pose(left, "index")
	_tick(10)
	check(rig.global_position == start, "wait for release in lift")
	_pose(left)
	_tick(5)
	check(controls._feet().is_equal_approx(controls._arrival.global_position), "left pinch exits lift")
	start = rig.global_position
	_pose(left, "index")
	_tick(10)
	check(office.travel.preview == Office.Travel.Preview.VALID, "tracked left hand previews landing")
	left.has_tracking_data = false
	_tick()
	left.has_tracking_data = true
	_tick(12)
	_pose(left)
	check(rig.global_position == start and not office.travel.preview, "tracking loss cannot land")
	_pose(left, "index")
	_tick(10)
	var landing := office.travel.preview_point
	_pose(left)
	check(rig.global_position != start and controls._feet().is_equal_approx(landing), "release lands on preview")
	XRServer.remove_tracker(left)
	_close()


func _hand_choose(right: XRHandTracker, label: String) -> void:
	var item := _button(label)
	check(item != null, "hand choice: " + label)
	if item:
		var point := item.global_position
		_pose(right, "", point)
		_pose(right, "index", point)
		_pose(right)


func test_hand_controls_smooth_push_stops_on_release_and_controller_return() -> void:
	_mount()
	var left := _tracked_hand(true)
	var right := _tracked_hand(false)
	rig.sample(false)
	_pose(right)
	_pose(left)
	_pose(left, "index")
	_tick(10)
	_pose(left)
	_tick(5)
	_pose(left, "middle")
	_pose(left)
	_hand_choose(right, "Teleport")
	check(office.travel.smooth_walk, "switch to smooth without controllers")
	_pose(left, "middle")
	_pose(left)
	var start := rig.global_position
	_pose(left, "index")
	_tick(12)
	check(rig.global_position == start, "pinching alone is stationary")
	_pose(left, "index", Vector3.INF, 0.18)
	_tick(5)
	check(rig.global_position != start and office.travel.vignette > 0, "push walks")
	_pose(left)
	start = rig.global_position
	_tick(5)
	check(rig.global_position == start and office.travel.vignette == 0, "release stops")
	_pose(left, "index")
	_pose(left, "index", Vector3.INF, 0.18)
	_tick(10)
	rig.input_active = true
	_tick()
	start = rig.global_position
	_tick(5)
	check(rig.global_position == start and office.travel.vignette == 0, "controller takeover stops walking")
	rig.sample(false)
	_tick(12)
	_pose(left)
	check(rig.global_position == start, "no held push on return")
	XRServer.remove_tracker(right)
	XRServer.remove_tracker(left)
	_close()


func test_hand_voice_requires_consent_and_fresh_send_or_enter() -> void:
	for desk: bool in [false, true]:
		peer = Wire.new()
		_mount()
		devices.pipes.monitor_stderr = devices.pipes.NO_PROCESS_LATENCY
		_hop()
		var key := controls._last_hop_key
		var target := controls._people[key].bounds.get_center()
		var left := _tracked_hand(true)
		var right := _tracked_hand(false)
		rig.sample(false)
		_pose(left)
		_pose(right, "", target)
		_pose(right, "middle", target)
		_pose(right, "", target)
		check(devices.pipes.commands.is_empty(), "voice is opt-in")
		_pose(left, "middle")
		_pose(left)
		_hand_choose(right, "Allow headset mic")
		_pose(left, "middle")
		_pose(left)
		_pose(right, "", target)
		if desk:
			_pose(right, "index", target)
			_pose(right, "", target)
			check(session.focused_agent_key == key and _frames("terminal.begin").is_empty(), "read only")
			_pose(left, "index")
			_pose(left)
			check(_frames("terminal.begin").size() == 1, "explicit hand drive request")
			peer.received.emit({"type":"terminal.state", "agent_key":key, "ready":true, "input_id":"live"})
			_tick(2)
		_pose(right, "middle", target)
		_wait_for_audio()
		check(office.voice.mic_active and _button("MIC") != null, "visible hand recording")
		_pose(right, "", target)
		_wait_for_stop()
		check(_frames("terminal.key").is_empty() and _frames("talk.begin").is_empty(), "release never submits")
		if desk and peer.clips:
			peer.received.emit({"type":"voice.end", "clip_id":peer.clips[0], "error":""})
			_tick(2)
		_hand_choose(right, "Enter" if desk else "Send")
		check(_frames("terminal.key" if desk else "talk.begin").size() == 1, "one pointed confirmation")
		XRServer.remove_tracker(left)
		XRServer.remove_tracker(right)
		_close()


func test_middle_joint_loss_discards_capture_and_requires_an_open_hand() -> void:
	_mount()
	_opt_in()
	_hop()
	var target := controls._people[controls._last_hop_key].bounds.get_center()
	var right := _tracked_hand(false)
	var left := _tracked_hand(true)
	rig.sample(false)
	_pose(left)
	_pose(right, "", target)
	_pose(right, "middle", target)
	_wait_for_audio()
	check(office.voice.mic_active, "recording before tracking loss")
	right.set_hand_joint_flags(XRHandTracker.HAND_JOINT_MIDDLE_FINGER_TIP, 0)
	_tick()
	_pose(right, "middle", target)
	_tick(4)
	check(not office.voice.can_cancel and peer.clips.is_empty(), "loss cannot release or restart capture")
	_wait_for_stop()
	_pose(right, "", target)
	_pose(right, "middle", target)
	check(office.voice.mic_active, "fresh pinch starts a new take")
	rig.input_active = true
	_tick(3)
	check(not office.voice.can_cancel and peer.clips.is_empty(), "handoff discards the take")
	XRServer.remove_tracker(right)
	XRServer.remove_tracker(left)
	_close()


func test_hands_can_change_floors_and_exit_when_disconnected() -> void:
	_mount()
	var left := _tracked_hand(true)
	var right := _tracked_hand(false)
	rig.sample(false)
	_pose(left)
	_pose(right)
	_pose(left, "middle")
	_pose(left)
	_hand_choose(right, "Floors")
	var destination := 3 - binder.current_floor
	_hand_choose(right, "Floor %02d" % destination)
	_tick(5)
	check(binder.current_floor == destination and not office.travel.relocating, "complete covered hand floor change")
	var exits: Array[int] = [0]
	office.exit_requested.connect(func() -> void: exits[0] += 1)
	peer.host_state = "reconnecting"
	_tick(3)
	_pose(left, "middle")
	_pose(left)
	_hand_choose(right, "Exit VR")
	check(exits[0] == 1, "hands can exit during reconnect")
	XRServer.remove_tracker(right)
	XRServer.remove_tracker(left)
	_close()


func test_lift_directory_only_shows_the_current_hand_pointer() -> void:
	_mount()
	rig.global_position += controls._lift_panel.approach - controls._feet()
	var left := _tracked_hand(true)
	var right := _tracked_hand(false)
	rig.sample(false)
	var panel := controls._lift_panel.bounds.get_center()
	_pose(left)
	_pose(right, "", panel)
	_pose(right, "index", panel)
	var floor_button := _button("Floor 02 ·")
	check(floor_button != null and not office.reader.beam.visible, "directory replaces the office beam")
	if floor_button:
		var ink := floor_button.modulate
		_pose(right, "", floor_button.global_position)
		check(floor_button.modulate != ink and _button("●") != null, "hand highlights the selected floor")
		right.has_tracking_data = false
		_tick()
		check(floor_button.modulate == ink and _button("●") == null, "missing hand clears pointer and highlight")
	XRServer.remove_tracker(right)
	XRServer.remove_tracker(left)
	_close()
