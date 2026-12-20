extends SceneTree

const Desktop = preload("res://core/interaction/desktop.gd")
const Loader = preload("res://core/world_loader.gd")
const Card = preload("res://core/settings/graphics_card.gd")
const SessionState = preload("res://core/session.gd")
const Sheep = preload("res://characters/sheep/sheep_brain.gd")

class Peer extends "res://core/link/link.gd":
	var frames: Array[Dictionary] = []
	var hold_receipt := false
	func send(frame: Dictionary) -> void:
		frames.append(frame)

	func clip(id: int, wav: PackedByteArray) -> void:
		assert(wav.size() > 44)
		if not hold_receipt:
			received.emit({"type":"voice.end", "clip_id":id, "error":""})

var peer := Peer.new()
var controls := Desktop.new()
var capture := AudioEffectCapture.new()
var loader := Loader.new()
var card := Card.new()
var shots := OS.get_environment("SPEECH_SHOTS")
var images: Dictionary[String, Image] = {}


func _initialize() -> void:
	_run.call_deferred()


func _key(key: Key) -> void:
	var k := InputEventKey.new()
	k.keycode = key
	if key == KEY_V:
		k.unicode = 118
	for down: bool in [true, false]:
		k.pressed = down
		root.push_input(k)


func _shot(label: String) -> void:
	if not shots.is_empty():
		for i in 5:
			await RenderingServer.frame_post_draw
		images[label] = root.get_texture().get_image()


func _run() -> void:
	var session := root.get_node("Session") as SessionState
	peer.mirror = session.mirror
	session.link = peer
	peer.state = Peer.State.READY
	root.add_child(loader)
	card.hide()
	root.add_child(card)
	loader.switch_to(&"meridian")
	var room := loader.world
	session.mirror.apply({"type":"world.snapshot", "rev":1, "machines":{"m":{"name":"Sky", "drive":true, "speech":true, "freshness":"live"}}, "agents":{
		"0":{"key":"0", "machineId":"m", "label":"Other"},
		"a":{"key":"a", "label":"Alba", "attention":"idle", "machineId":"m", "terminalId":"t", "paneId":"p",
		"agentKind":"pi", "freshness":"live", "target":{"binding":"one"}, "capabilities":{"send":true, "speak":true}}}})
	room.add_child(controls)
	controls.setup(room, loader.user, card, loader.binder)
	controls.terminal.mic.stream = null
	controls.set_physics_process(false)
	for frame in 6:
		await physics_frame
		await process_frame
	for tick in 240:
		controls.advance(1.0 / 60)
	capture.buffer_length = 4
	var bus := AudioServer.get_bus_index("Voice")
	AudioServer.add_bus_effect(bus, capture)
	await _roaming_mix(session)
	_key(KEY_TAB)
	_key(KEY_TAB)
	_key(KEY_ENTER)
	for tick in 1100:
		controls.advance(1.0 / 60)
	assert(controls.walk.seated and session.focused_agent_key == "a")
	var eye := controls.walk.eye
	var monitor := eye.transform
	var cells: Array[Dictionary] = []
	for line: String in ["Observatory   /   Sky survey", "", "  Atlas     working", "", "  Reading the star chart..."]:
		for ch in line.rpad(64):
			cells.append({"text":ch, "width":1, "flags":0, "fg":null, "bg":null})
	session.terminal_view.receive({"type":"desk.terminal.grid", "agent_key":"a", "seq":1,"cols":64,"rows":18,"cells":cells})
	assert(peer.frames.any(func(f: Dictionary) -> bool: return f.type == "terminal.begin"))
	peer.received.emit({"type":"terminal.state", "agent_key":"a", "ready":true, "input_id":"grant", "message":""})
	var receipt: String = peer.frames.filter(func(f: Dictionary) -> bool: return f.type == "speech.listen")[-1].confirm_id
	await create_timer(0.16).timeout
	if not shots.is_empty():
		await create_timer(3.2).timeout
	await _shot("monitor")
	for key: Key in [KEY_ESCAPE, KEY_V, KEY_NONE, KEY_M]:
		var mute := key == KEY_M
		if mute:
			session.mirror.agents.a.species = "penguin"
			session.mirror.changed.emit()
		peer.frames.clear()
		session.comfort.values.reduce_motion = key == KEY_V
		session.comfort.changed.emit()
		if key == KEY_ESCAPE:
			_key(KEY_F11)
			assert(controls.terminal.screen.visible)
		session.mirror.agents.a.attention = "working"
		session.mirror.changed.emit()
		if key == KEY_NONE:
			for menu: bool in [false, true]:
				peer.frames.clear()
				if menu:
					card.show()
				else:
					root.propagate_notification(MainLoop.NOTIFICATION_APPLICATION_FOCUS_OUT)
				assert(peer.frames[0].type == "speech.stop" and peer.frames[0].get("pause", false))
				peer.received.emit({"type":"voice.reply.text", "agent_key":"a", "confirm_id":receipt,
					"sentence_id":11, "text":"While away.", "final":true})
				assert(not controls.caption.visible and controls.caption.speaker.queue.is_empty())
				if menu:
					card.hide()
				else:
					root.propagate_notification(MainLoop.NOTIFICATION_APPLICATION_FOCUS_IN)
				assert(peer.frames.size() == 2 and peer.frames[-1].type == "speech.listen")
				assert(peer.frames[-1].input_id == "grant" and peer.frames[-1].confirm_id != receipt)
				receipt = peer.frames[-1].confirm_id
		if key == KEY_V:
			_key(KEY_V)
			_key(KEY_ENTER)
			assert(peer.frames[-1].key == "Enter" and peer.frames[-2].text == "v")
			assert(not peer.frames.any(func(f: Dictionary) -> bool: return f.type == "speech.listen"),
				"typing a follow-up must keep the receipt for the working turn")
		session.mirror.agents.a.attention = "done"
		session.mirror.changed.emit()
		var frame := {"type":"voice.reply.text", "agent_key":"a", "confirm_id":receipt,
			"sentence_id":12, "text":"Orion is rising just above the eastern horizon.", "final":false}
		peer.received.emit(frame)
		var packet := _tone(12, 2)
		peer.pcm.emit(packet)
		frame.final = true
		peer.received.emit(frame)
		await process_frame
		await process_frame
		for tick in 45:
			controls.advance(1.0 / 60)
		await create_timer(0.34).timeout
		var actor := loader.binder.stations[1].cues.actor
		var sheep := actor as Sheep
		if mute:
			var jaw := actor.get_node("Head/Jaw") as Node3D
			assert(jaw.rotation.x > 0.1 and controls.caption.speaker.global_position.distance_to(jaw.global_position) < 0.01)
		else:
			assert(sheep.input.speaking_envelope > 0.1 and sheep.input.user_position.is_equal_approx(eye.global_position))
		assert(eye.transform.is_equal_approx(monitor) and controls.caption.visible)
		if key == KEY_ESCAPE:
			assert(controls.terminal.screen.visible, "speaking must not switch away from fullscreen")
			await _shot("speaking")
		capture.clear_buffer()
		await create_timer(0.30).timeout
		var cutoff := capture.get_frames_available()
		if mute:
			session.comfort.values.speak_replies = false
			session.comfort.changed.emit()
		elif key == KEY_NONE:
			var button := controls.caption.stop_button
			var pos := button.get_global_rect().get_center() - Vector2(button.get_viewport_rect().size) / 2
			var pixel := eye.unproject_position(controls.caption.to_global(Vector3(pos.x, -pos.y, 0) * controls.caption.pixel_size))
			for down: bool in [true, false]:
				var click := InputEventMouseButton.new()
				click.position = pixel
				click.button_index = MOUSE_BUTTON_LEFT
				click.pressed = down
				root.push_input(click)
		else:
			_key(key)
		if key == KEY_V:
			var typed: Dictionary = peer.frames.pop_back()
			assert(typed.type == "terminal.key" and typed.text == "v" and not controls.terminal.mic.recording)
		assert(peer.frames[-1].type == ("speech.stop" if mute else "speech.listen") and session.focused_agent_key == "a")
		if not mute:
			receipt = peer.frames[-1].confirm_id
		frame.final = false
		peer.received.emit(frame)
		peer.pcm.emit(packet)
		for tick in 45:
			controls.advance(1.0 / 60)
		await create_timer(0.26).timeout
		if mute:
			assert((actor.get_node("Head/Jaw") as Node3D).rotation.x == 0)
			session.comfort.values.speak_replies = true
			session.comfort.changed.emit()
			receipt = peer.frames[-1].confirm_id
		else:
			assert(sheep.input.speaking_envelope == 0)
		assert(eye.transform.is_equal_approx(monitor))
		if key == KEY_ESCAPE:
			assert(controls.terminal.screen.visible, "restore fullscreen after speech")
			_key(KEY_ESCAPE)
			assert(controls.walk.seated and not controls.terminal.screen.visible)
		var mix := capture.get_buffer(capture.get_frames_available())
		if key == KEY_ESCAPE:
			var seated := _rms("seated", mix.slice(0, cutoff))
			assert(seated.y > 1.08 * seated.x, "Alba sits to the right of the guest")
		var last := -1
		var gap := 0
		for i in mix.size():
			if mix[i].length() > 0.0001:
				if last >= 0 and i < cutoff:
					gap = maxi(gap, i - last - 1)
				last = i
		# A continuous tone must survive even a full Dummy mixer burst.
		assert(gap < 0.002 * AudioServer.get_mix_rate(), "Silent frames inside tone: %d" % gap)
		var tail := (last - cutoff) * 1000 / AudioServer.get_mix_rate()
		print("Voice frames=", mix.size(), " tail_ms=", tail)
		assert(last > 0 and tail <= 100 and tail > -50)
	await _between_sentences(session, receipt)
	session.mirror.agents.a.pendingPrompt = true
	session.mirror.changed.emit()
	_key(KEY_UP)
	assert(peer.frames[-1].key == "Up")
	_key(KEY_ENTER)
	assert(peer.frames[-1].key == "Enter" and not peer.frames[-1].has("speak"), "approval stays in the TUI")
	AudioServer.remove_bus_effect(bus, AudioServer.get_bus_effect_count(bus) - 1)
	await _shot("restored")
	await _preview_settings(session)
	loader.queue_free()
	await create_timer(0.25).timeout
	for label in images:
		assert(images[label].save_png(shots.path_join(label + ".png")) == OK)
	quit()


func _tone(id: int, seconds: int) -> PackedByteArray:
	var packet := PackedByteArray()
	packet.resize(16 + 48000 * seconds)
	packet.encode_u32(0, 1)
	packet.encode_u32(4, id)
	packet.encode_u32(12, 2)
	for i in 24000 * seconds:
		packet.encode_s16(16 + 2 * i, roundi(sin(i * TAU * 660 / 24000) * 5600))
	return packet


func _rms(label: String, mix: PackedVector2Array) -> Vector2:
	assert(not mix.is_empty())
	var power := Vector2.ZERO
	for sample in mix:
		power += sample * sample
	power /= mix.size()
	var rms := Vector2(sqrt(power.x), sqrt(power.y))
	print("Voice RMS ", label, " L/R=", rms)
	return rms


func _levels(label: String) -> Vector2:
	# Allow for the pan ramp and a full 4096-frame Dummy mixer burst.
	await create_timer(0.22).timeout
	capture.clear_buffer()
	await create_timer(0.20).timeout
	return _rms(label, capture.get_buffer(capture.get_frames_available()))


func _take(key: String) -> Dictionary:
	var target := controls._people[key]
	loader.user.position = target.approach
	controls.walk.eye.look_at(target.bounds.get_center())
	_key(KEY_V)
	var begin := peer.frames[-1]
	assert(begin.type == "talk.begin" and begin.agent_key == key)
	var input := PackedVector2Array()
	input.resize(4000)
	controls.gaze_voice.mic.feed(input, 16000)
	controls.walk.eye.rotation = Vector3.ZERO
	_key(KEY_V)
	var frame := {"type":"voice.reply.text", "agent_key":key, "confirm_id":"talk-%d" % begin.clip_id,
		"sentence_id":11, "text":"Testing the stereo mix.", "final":false}
	peer.received.emit(frame)
	peer.pcm.emit(_tone(11, 4))
	frame.final = true
	peer.received.emit(frame)
	return frame


func _roaming_mix(session: SessionState) -> void:
	var eye := controls.walk.eye
	var start := loader.user.transform
	var head := eye.transform
	var agents := session.mirror.agents
	var lead: Dictionary = agents.a
	lead.previewStamp = "test"
	lead.capabilities.dictate = true
	agents.h = lead.merged({"key":"h", "parentKey":"a", "helper":true, "terminalId":"helper",
		"paneId":"h", "target":null}, true)
	session.mirror.changed.emit()
	controls.gaze_voice.mic.stream = null
	_take("a")
	var seat := controls._people.a.desk.get_node("seat_mascot") as Node3D
	eye.global_position = seat.global_position + Vector3(1.2, 0.4, 0.9)
	var left := await _levels("roaming left")
	eye.rotate_y(PI)
	var right := await _levels("turned")
	eye.global_position += Vector3.LEFT * 2.4
	var moved := await _levels("walked past")
	eye.global_position += Vector3.FORWARD * 13
	var far := await _levels("distant")
	assert(left.x > 1.4 * left.y and right.y > 1.4 * right.x and moved.x > 1.4 * moved.y)
	assert(left.length() > 0.1 and far.length() > left.length() * 0.4 and far.length() < left.length() * 0.85)
	_key(KEY_ESCAPE)
	assert(peer.frames[-1].type == "voice.cancel")
	eye.transform = head
	await _helper_mix(session)
	agents.erase("h")
	session.mirror.changed.emit()
	await _same_floor_promotion_mix(session)
	loader.user.transform = start
	eye.transform = head


func _same_floor_promotion_mix(session: SessionState) -> void:
	var agents := session.mirror.agents
	var saved_zero: Dictionary = agents["0"]
	var lead: Dictionary = agents.a
	agents["u"] = lead.merged({"key":"u", "label":"Unbound", "terminalId":"tu", "paneId":"pu", "target":null}, true)
	session.mirror.changed.emit()
	var before_place := loader.binder.seating.location("u")
	# Vacate desk 1 so confirming the unbound agent reallocates it onto desk 1 of the same floor.
	agents.erase("0")
	session.mirror.changed.emit()
	_take("u")
	var u_row: Dictionary = agents["u"]
	var promoted := u_row.merged({"key":"conv:m:u", "previewStamp":"promoted-lead", "target":{"binding":"lead-session"}}, true)
	agents.erase("u")
	agents["conv:m:u"] = promoted
	session.mirror.changed.emit()
	var after_place := loader.binder.seating.location("conv:m:u")
	assert(after_place.x == before_place.x and after_place.y != before_place.y)
	assert(peer.frames[-1].type != "voice.cancel")
	var next_actor: Node3D = loader.binder.stations[after_place.y - 1].cues.actor
	assert(controls.gaze_voice.speaker.roaming_source.get_ref() == next_actor)
	var levels := await _levels("lead promoted same floor")
	assert(levels.length() > 0.05)
	_key(KEY_ESCAPE)
	assert(peer.frames[-1].type == "voice.cancel")
	agents.erase("conv:m:u")
	agents["0"] = saved_zero
	session.mirror.changed.emit()


func _helper_mix(session: SessionState) -> void:
	var agents := session.mirror.agents
	var reply := _take("h")
	var mini := loader.binder.stations[1].team.targets()["h"]
	var helper := await _levels("helper")
	mini.position.x += 2
	var shifted := await _levels("helper moved")
	assert(helper.x > 1.25 * helper.y and shifted.y > 1.25 * shifted.x)
	# An unbound helper acquiring its first confirmed session rekeys and replaces its miniature.
	var helper_row: Dictionary = agents.h
	var promoted: Dictionary = helper_row.merged({"key":"conv:m:h", "previewStamp":"promoted", "target":{"binding":"helper-session"}}, true)
	agents.erase("h")
	agents["conv:m:h"] = promoted
	session.mirror.changed.emit()
	assert(not is_instance_valid(mini))
	var next_mini: Node3D = loader.binder.stations[1].team.targets()["conv:m:h"]
	assert(is_instance_valid(next_mini) and peer.frames[-1].type != "voice.cancel")
	var after_promote := await _levels("helper promoted")
	assert(after_promote.length() > 0.05 and after_promote.x > 1.25 * after_promote.y)
	next_mini.position.x += 2
	var moved_promoted := await _levels("helper promoted moved")
	assert(moved_promoted.y > 1.25 * moved_promoted.x)
	# Restore unbound key and verify pre-receipt promotion preserves the take while still waiting for voice.end.
	_key(KEY_ESCAPE)
	assert(peer.frames[-1].type == "voice.cancel")
	agents.erase("conv:m:h")
	agents.h = promoted.merged({"key":"h", "previewStamp":"test", "target":null}, true)
	session.mirror.changed.emit()
	mini = loader.binder.stations[1].team.targets()["h"]
	var target := controls._people["h"]
	loader.user.position = target.approach
	controls.walk.eye.look_at(target.bounds.get_center())
	peer.hold_receipt = true
	_key(KEY_V)
	var begin := peer.frames[-1]
	assert(begin.type == "talk.begin" and begin.agent_key == "h")
	var clip_id: int = begin.clip_id
	var input := PackedVector2Array()
	input.resize(4000)
	controls.gaze_voice.mic.feed(input, 16000)
	controls.walk.eye.rotation = Vector3.ZERO
	_key(KEY_V)
	peer.hold_receipt = false
	assert(not controls.gaze_voice.mic.recording)
	var away_prior: Dictionary = promoted.merged({"key":"conv:m:old", "previewStamp":"old", "freshness":"away", "target":null}, true)
	agents.erase("h")
	agents["conv:m:old"] = away_prior
	agents["conv:m:h"] = promoted
	session.mirror.changed.emit()
	assert(not is_instance_valid(mini))
	next_mini = loader.binder.stations[1].team.targets()["conv:m:h"]
	assert(is_instance_valid(next_mini) and peer.frames[-1].type != "voice.cancel")
	var pre_reply := {"type":"voice.reply.text", "agent_key":"h", "confirm_id":"talk-%d" % clip_id, "sentence_id":900, "text":"Too early.", "final":true}
	peer.received.emit(pre_reply)
	assert(controls.gaze_voice.speaker.queue.is_empty())
	peer.received.emit({"type":"voice.end", "clip_id":clip_id, "error":""})
	peer.received.emit({"type":"voice.reply.text", "agent_key":"h", "confirm_id":"talk-%d" % clip_id, "sentence_id":901, "text":"Ready.", "final":false})
	peer.pcm.emit(_tone(901, 4))
	peer.received.emit({"type":"voice.reply.text", "agent_key":"h", "confirm_id":"talk-%d" % clip_id, "sentence_id":901, "text":"Ready.", "final":true})
	var pre_receipt_levels := await _levels("helper promoted before receipt")
	assert(pre_receipt_levels.length() > 0.05 and pre_receipt_levels.x > 1.25 * pre_receipt_levels.y)
	next_mini.position.x += 2
	var pre_receipt_moved := await _levels("helper promoted before receipt moved")
	assert(pre_receipt_moved.y > 1.25 * pre_receipt_moved.x)
	# Restore unbound key for the replacement/freed checks below.
	_key(KEY_ESCAPE)
	assert(peer.frames[-1].type == "voice.cancel")
	agents.erase("conv:m:old")
	agents.erase("conv:m:h")
	agents.h = promoted.merged({"key":"h", "previewStamp":"test", "target":null}, true)
	session.mirror.changed.emit()
	reply = _take("h")
	mini = loader.binder.stations[1].team.targets()["h"]
	# The helper key and stamp survive replacement of its parent.
	agents.a.target.binding = "replacement"
	session.mirror.changed.emit()
	assert(peer.frames[-1].type == "voice.cancel")
	reply.final = false
	peer.received.emit(reply)
	peer.pcm.emit(_tone(11, 1))
	var stopped := await _levels("replaced")
	assert(stopped.length() < 0.0001 and controls.gaze_voice.speaker.queue.is_empty())
	# A model swap frees the original miniature without changing its identity.
	_take("h")
	agents.h.species = "penguin"
	session.mirror.changed.emit()
	assert(not is_instance_valid(mini))
	var lost := await _levels("source freed before playback")
	assert(lost.length() < 0.0001 and peer.frames[-1].type == "voice.cancel")
	assert(not controls.gaze_voice.speaker.playing and controls.gaze_voice.speaker.queue.is_empty())


func _between_sentences(session: SessionState, receipt: String) -> void:
	_key(KEY_F11)
	assert(controls.terminal.screen.visible)
	session.mirror.agents.a.attention = "working"
	session.mirror.changed.emit()
	session.mirror.agents.a.attention = "done"
	session.mirror.changed.emit()
	var frame := {"type":"voice.reply.text", "agent_key":"a", "confirm_id":receipt,
		"sentence_id":14, "text":"First sentence.", "final":false, "more":true}
	peer.received.emit(frame)
	var packet := PackedByteArray()
	packet.resize(16 + 9600)
	packet.encode_u32(0, 1)
	packet.encode_u32(4, 14)
	packet.encode_u32(12, 2)
	peer.pcm.emit(packet)
	frame.final = true
	peer.received.emit(frame)
	await create_timer(0.08).timeout
	assert(controls.caption.visible and controls.terminal.screen.visible)
	await create_timer(0.45).timeout
	assert(controls.caption.speaker.queue.is_empty() and controls.caption.visible)
	peer.frames.clear()
	session.mirror.agents.a.attention = "working"
	session.mirror.changed.emit()
	assert(not controls.caption.visible and controls.terminal.screen.visible, "new work keeps fullscreen between sentences")
	assert(not peer.frames.any(func(f: Dictionary) -> bool: return str(f.type).begins_with("speech.")))
	session.mirror.agents.a.attention = "done"
	session.mirror.changed.emit()
	frame.sentence_id += 1
	frame.final = false
	frame.more = false
	peer.received.emit(frame)
	assert(controls.caption.visible, "the existing receipt still accepts the new turn")
	_key(KEY_ESCAPE)
	_key(KEY_ESCAPE)


func _preview_settings(session: SessionState) -> void:
	var notice := controls.feedback.find_child("SpeechNotice", true, false) as Label
	assert(not notice.visible, "startup and settings changes show no notice")
	var shortcut := InputEventKey.new()
	shortcut.keycode = KEY_S
	shortcut.ctrl_pressed = true
	shortcut.shift_pressed = true
	shortcut.pressed = true
	shortcut.alt_pressed = true
	assert(not session.speech_shortcut(shortcut))
	shortcut.alt_pressed = false
	var machine: Dictionary = session.mirror.machines.m
	machine.erase("speech")
	session.mirror.changed.emit()
	root.push_input(shortcut)
	assert(peer.frames[-1].type == "terminal.key" and peer.frames[-1].key == "s")
	assert(not notice.visible and session.comfort.enabled("speak_replies"))
	machine.speech = true
	session.mirror.changed.emit()
	peer.frames.clear()
	var focus := root.gui_get_focus_owner()
	root.push_input(shortcut)
	assert(not session.comfort.enabled("speak_replies"))
	assert(notice.visible and notice.text == "Spoken replies off")
	shortcut.echo = true
	root.push_input(shortcut)
	shortcut.echo = false
	shortcut.pressed = false
	root.push_input(shortcut)
	assert(notice.text == "Spoken replies off" and not session.comfort.enabled("speak_replies"))
	await _shot("seated-off")
	var rect := notice.get_global_rect()
	var screen := root.get_visible_rect().size
	assert(absf(rect.get_center().x - screen.x / 2.0) <= 1 and screen.y - rect.end.y == 32)
	_key(KEY_F11)
	assert(controls.terminal.screen.visible)
	await create_timer(0.65).timeout
	shortcut.pressed = true
	for i in 3:
		root.push_input(shortcut)
	session.mirror.changed.emit()
	assert(notice.visible and notice.text == "Spoken replies on" and session.comfort.enabled("speak_replies"))
	assert(root.gui_get_focus_owner() == focus and notice.mouse_filter == Control.MOUSE_FILTER_IGNORE)
	assert(not peer.frames.any(func(f: Dictionary) -> bool: return f.type == "terminal.key"))
	await _shot("fullscreen-on")
	await create_timer(1.65).timeout
	assert(notice.text == "Spoken replies on", "latest press restarts the notice")
	await create_timer(0.75).timeout
	assert(not notice.visible)
	await _shot("fullscreen-clear")
	_key(KEY_ESCAPE)
	_key(KEY_ESCAPE)
	assert(not controls.walk.seated)
	await create_timer(0.4).timeout
	controls.feedback.caption("Footsteps")
	root.push_input(shortcut)
	assert(not notice.get_global_rect().intersects(controls.feedback._caption.get_global_rect()))
	assert(notice.visible and notice.text == "Spoken replies off")
	await _shot("roaming-off")
	await create_timer(2.4).timeout
	assert(not notice.visible)
	await _shot("roaming")
	if DisplayServer.get_name() == "headless":
		root.size = Vector2i(1280, 720)
	session.mirror.agents.a.capabilities.dictate = true
	session.mirror.changed.emit()
	card.show()
	await process_frame
	var roam := card.find_child("RoamingDisclosure", true, false) as Button
	var office := card.find_child("OfficeDisclosure", true, false) as Button
	var desk := card.find_child("DeskDisclosure", true, false) as Button
	assert(not card._bindings.talk.is_visible_in_tree())
	roam.button_pressed = true
	await process_frame
	assert(card._bindings.talk.is_visible_in_tree() and card._bindings.talk.text == "V")
	assert(card._bindings.dismiss.text == "X")
	await _shot("controls-roaming")
	if not shots.is_empty():
		for action: String in ["talk", "dismiss"]:
			assert(card._list.get_global_rect().encloses(card._bindings[action].get_global_rect()))
	card._bindings.next_target.pressed.emit()
	_key(KEY_N)
	var previous := card.find_child("PreviousAgent", true, false) as Label
	assert(previous.text == "Shift+N")
	roam.button_pressed = false
	office.button_pressed = true
	await process_frame
	var alert := card.find_child("NextAlert", true, false) as Label
	assert(alert.text == "Ctrl+Shift+E")
	await _shot("controls-office")
	office.button_pressed = false
	desk.button_pressed = true
	await process_frame
	var dictate := card.find_child("Dictate", true, false) as Label
	var spoken := card.find_child("SpokenReplies", true, false) as Label
	assert(dictate.is_visible_in_tree() and dictate.text == "Ctrl+Shift+Space")
	assert(spoken.is_visible_in_tree() and spoken.text == "Ctrl+Shift+S")
	await _shot("controls-desk")
	desk.button_pressed = false
	assert(card._voice_controls.is_visible_in_tree() and card._previews.size() == 21)
	assert(not card._previews.vera.is_visible_in_tree(), "settings start with Voices collapsed")
	var disclosure := card.find_child("VoicesDisclosure", true, false) as Button
	card._list.ensure_control_visible(disclosure)
	await _shot("settings")
	disclosure.button_pressed = true
	await process_frame
	assert(card._previews.george.is_visible_in_tree() and not card._previews.vera.is_visible_in_tree())
	assert(card._hearts.george.button_pressed and not card._hearts.vera.button_pressed)
	var more := card.find_child("OtherVoicesDisclosure", true, false) as Button
	await process_frame
	await process_frame
	await _shot("voices")
	assert(card._list.get_global_rect().encloses(card._previews.george.get_global_rect()), "favorite preview is on screen")
	more.button_pressed = true
	await process_frame
	assert(card._previews.vera.is_visible_in_tree())
	assert(card._previews.george.get_parent().get_parent().get_index() < more.get_index())
	assert(card._previews.vera.get_parent().get_parent().get_index() > more.get_index())
	await process_frame
	await process_frame
	await _shot("other-voices")
	assert(card._list.get_global_rect().encloses(card._previews.azelma.get_global_rect()), "other previews are on screen")
	card._list.ensure_control_visible(card._previews.vera)
	peer.frames.clear()
	card._previews.vera.pressed.emit()
	var sample: Dictionary = peer.frames[-1]
	assert(sample.type == "speech.preview" and sample.voice == "vera" and not sample.has("agent_key"))
	assert(card._previews.vera.text == "Stop" and not controls.caption.visible)
	card._previews.george.pressed.emit()
	assert(peer.frames.size() == 3 and peer.frames[1].type == "speech.stop" and peer.frames[2].voice == "george")
	peer.received.emit({"type":"speech.preview.audio", "confirm_id":sample.confirm_id, "sentence_id":18, "final":true})
	assert(card._previews.george.text == "Stop", "late audio cannot stop or replace a different preview")
	var current: Dictionary = peer.frames[-1]
	peer.received.emit({"type":"speech.preview.audio", "confirm_id":current.confirm_id,
		"sentence_id":19, "final":true, "error":"Voice unavailable"})
	assert(card._previews.george.text == "Unavailable")
	card._previews.vera.pressed.emit()
	more.button_pressed = false
	assert(card._preview.voice.is_empty() and peer.frames[-1].type == "speech.stop", "collapse stops the preview")
	session.comfort.favorite("vera", true)
	assert(card._previews.vera.is_visible_in_tree() and card._previews.vera.get_parent().get_parent().get_index() < more.get_index())
	card._previews.vera.pressed.emit()
	card.hide()
	assert(not disclosure.button_pressed and card._preview.voice.is_empty() and peer.frames[-1].type == "speech.stop")
	peer.receive({"v":1, "type":"link.state", "state":"reconnecting"})
	card.show()
	assert(not card._voice_controls.is_visible_in_tree() and not session.speech_shortcut(shortcut))
	peer.receive({"v":1, "type":"link.state", "state":"connected"})
	assert(card._voice_controls.is_visible_in_tree())
	root.push_input(shortcut)
	root.push_input(shortcut)
	assert(notice.visible and notice.text == "Spoken replies off")
	machine.erase("speech")
	session.mirror.changed.emit()
	assert(not card._voice_controls.is_visible_in_tree() and not notice.visible)
	assert(not session.speech_shortcut(shortcut) and not session.comfort.enabled("speak_replies"))
	roam.button_pressed = true
	desk.button_pressed = true
	assert(not card._bindings.talk.is_visible_in_tree() and not spoken.is_visible_in_tree())
	assert(dictate.is_visible_in_tree(), "seated dictation can work without spoken replies")
	var caps: Dictionary = session.mirror.agents.a.capabilities
	caps.erase("dictate")
	session.mirror.changed.emit()
	assert(not dictate.is_visible_in_tree() and card._bindings.dismiss.is_visible_in_tree())
	await process_frame
	card._list.ensure_control_visible(card._bindings.dismiss)
	await _shot("vanilla-settings")
