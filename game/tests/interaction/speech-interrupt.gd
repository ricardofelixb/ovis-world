extends SceneTree

const Desktop = preload("res://core/interaction/desktop.gd")
const Loader = preload("res://core/world_loader.gd")
const Card = preload("res://core/settings/graphics_card.gd")
const SessionState = preload("res://core/session.gd")
const Sheep = preload("res://characters/sheep/sheep_brain.gd")

class Peer extends "res://core/link/link.gd":
	var frames: Array[Dictionary] = []
	var watches: Array[Dictionary] = []
	var hold_receipt := false
	func send(frame: Dictionary) -> void:
		# The office reads usage and watches its boards on every connect, whatever the player does.
		if frame.type == "prs.watch":
			watches.append(frame)
		elif frame.type != "usage.read":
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


func _key(key: Key, ctrl_shift := false) -> void:
	var k := InputEventKey.new()
	k.ctrl_pressed = ctrl_shift
	k.shift_pressed = ctrl_shift
	k.keycode = key
	if key == KEY_V:
		k.unicode = 118
	elif key == KEY_R:
		k.unicode = 114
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
	await _shot("monitor")
	_key(KEY_F11)
	assert(controls.terminal.screen.visible)
	root.propagate_notification(MainLoop.NOTIFICATION_APPLICATION_FOCUS_OUT)
	root.propagate_notification(MainLoop.NOTIFICATION_APPLICATION_FOCUS_IN)
	_key(KEY_S, true)
	assert(peer.frames[-1].type == "terminal.key" and peer.frames[-1].key == "s")
	_key(KEY_V)
	_key(KEY_R)
	_key(KEY_ENTER)
	assert(peer.frames[-1].key == "Enter" and peer.frames[-2].text == "r" and peer.frames[-3].text == "v" and not controls.terminal.mic.recording)
	for status: String in ["working", "done"]:
		session.mirror.agents.a.attention = status
		session.mirror.changed.emit()
	assert(not peer.frames.any(func(f: Dictionary) -> bool: return str(f.type).begins_with("speech.")))
	peer.received.emit({"type":"voice.reply.text", "agent_key":"a", "confirm_id":"grant",
		"sentence_id":12, "text":"Late reply.", "final":false})
	peer.pcm.emit(_tone(12, 1))
	assert(controls.gaze_voice.speaker.queue.is_empty() and controls.terminal.screen.visible)
	assert(eye.transform.is_equal_approx(monitor) and controls.terminal._id == "grant")
	_key(KEY_F11)
	assert(controls.walk.seated and not controls.terminal.screen.visible)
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


# With the 660 Hz probe, a leading right ear gives a negative cross product.
# Use the second block panned right to exclude the mixer's gain ramp.
func _right_ear_leads(mix: PackedVector2Array) -> bool:
	var blocks := 0
	for start in range(0, mix.size() - 512, 512):
		var power := Vector2.ZERO
		var phase := 0.0
		for i in range(start, start + 512):
			power += mix[i] * mix[i]
			phase += mix[i].cross(mix[i + 1])
		if power.y > 1.8 * power.x:
			blocks += 1
			if blocks == 2:
				return phase < 0
	return false


func _levels(label: String) -> Vector2:
	# Allow for the pan ramp and a full 4096-frame Dummy mixer burst.
	await create_timer(0.22).timeout
	capture.clear_buffer()
	await create_timer(0.20).timeout
	return _rms(label, capture.get_buffer(capture.get_frames_available()))


func _take(key: String, audible := true, seconds := 4) -> Dictionary:
	var target := controls._people[key]
	loader.user.position = target.approach
	controls.walk.eye.look_at(target.bounds.get_center())
	_key(KEY_V)
	var begin := peer.frames[-1]
	assert(begin.type == "talk.begin" and begin.agent_key == key and begin.has("voice") == audible)
	var actor: Node3D = controls.gaze_voice._source_for(key)
	assert(is_instance_valid(actor) and actor.call(&"is_listening"))
	var input := PackedVector2Array()
	input.resize(4000)
	controls.gaze_voice.mic.feed(input, 16000)
	controls.walk.eye.rotation = Vector3.ZERO
	_key(KEY_V)
	assert(not actor.call(&"is_listening"))
	var frame := {"type":"voice.reply.text", "agent_key":key, "confirm_id":"talk-%d" % begin.clip_id,
		"sentence_id":11, "text":"Testing the stereo mix.", "final":false}
	peer.received.emit(frame)
	peer.pcm.emit(_tone(11, seconds))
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
	var lead_actor := controls.gaze_voice._source_for("a") as Sheep
	var target_a := controls._people["a"]
	loader.user.position = target_a.approach
	eye.look_at(target_a.bounds.get_center())
	await _setup_hints()
	peer.hold_receipt = true
	_key(KEY_V)
	var sample_in := PackedVector2Array()
	sample_in.resize(4000)
	controls.gaze_voice.mic.feed(sample_in, 16000)
	_key(KEY_V)
	assert(lead_actor.is_preparing(), "second V enters preparing while transcribing")
	_key(KEY_ESCAPE)
	assert(not lead_actor.is_preparing(), "Esc during transcription clears preparing")
	_key(KEY_V)
	var err_clip: int = peer.frames[-1].clip_id
	controls.gaze_voice.mic.feed(sample_in, 16000)
	_key(KEY_V)
	assert(lead_actor.is_preparing(), "second V enters preparing before error receipt")
	peer.received.emit({"type":"voice.end", "clip_id":err_clip, "error":"Couldn't transcribe that"})
	assert(not lead_actor.is_preparing(), "voice.end error clears preparing")
	# Esc after a successful voiced send (before reply starts) clears preparing.
	_key(KEY_V)
	var esc_clip: int = peer.frames[-1].clip_id
	controls.gaze_voice.mic.feed(sample_in, 16000)
	_key(KEY_V)
	peer.received.emit({"type":"voice.end", "clip_id":esc_clip, "error":""})
	assert(lead_actor.is_preparing(), "successful voiced send keeps preparing while waiting for reply")
	_key(KEY_ESCAPE)
	assert(not lead_actor.is_preparing(), "Esc after send clears preparing")
	# A voice.reply.text error after send clears preparing.
	_key(KEY_V)
	var reply_err_clip: int = peer.frames[-1].clip_id
	controls.gaze_voice.mic.feed(sample_in, 16000)
	_key(KEY_V)
	peer.received.emit({"type":"voice.end", "clip_id":reply_err_clip, "error":""})
	assert(lead_actor.is_preparing(), "voiced send keeps preparing before reply error")
	peer.received.emit({"type":"voice.reply.text", "agent_key":"a", "confirm_id":"talk-%d" % reply_err_clip,
		"sentence_id":99, "text":"", "final":true, "error":"Voice unavailable"})
	assert(not lead_actor.is_preparing(), "voice reply error clears preparing")
	# A fast done transition arriving before voice.end must not re-arm preparing on receipt.
	_key(KEY_V)
	var fast_done_clip: int = peer.frames[-1].clip_id
	controls.gaze_voice.mic.feed(sample_in, 16000)
	_key(KEY_V)
	assert(lead_actor.is_preparing(), "fast-done test enters preparing on second V")
	lead.attention = "done"
	lead.finish = {"pc":"m", "pane":"p", "epoch":"e", "id":88}
	session.mirror.changed.emit()
	peer.received.emit({"type":"voice.end", "clip_id":fast_done_clip, "error":""})
	assert(not lead_actor.is_preparing(), "done transition before voice.end is not overridden by post-send grace")
	_key(KEY_ESCAPE)
	lead.attention = "idle"
	lead.erase("finish")
	session.mirror.changed.emit()
	peer.hold_receipt = false
	session.comfort.change("master", 0)
	_take("a", false)
	assert(controls.gaze_voice.speaker.queue.is_empty())
	assert(lead_actor.is_preparing(), "muted send keeps post-send preparing grace until working")
	lead_actor.set_preparing(0.0)
	session.comfort.change("master", 100)
	_take("a")
	var seat := controls._people.a.desk.get_node("seat_mascot") as Node3D
	eye.global_position = seat.global_position + Vector3(1.2, 0.4, 0.9)
	var left := await _levels("roaming left")
	var sheep := loader.binder.stations[1].cues.actor as Sheep
	assert(sheep.input.speaking_envelope > 0.1)
	capture.clear_buffer()
	eye.rotate_y(PI)
	await create_timer(.22).timeout
	assert(_right_ear_leads(capture.get_buffer(capture.get_frames_available())),
		"the right ear must lead as soon as the voice pans right")
	var right := await _levels("turned")
	eye.global_position += Vector3.LEFT * 2.4
	var moved := await _levels("walked past")
	eye.global_position += Vector3.FORWARD * 13
	var far := await _levels("distant")
	assert(left.x > 1.4 * left.y and right.y > 1.4 * right.x and moved.x > 1.4 * moved.y)
	assert(left.length() > 0.1 and far.length() > left.length() * 0.4 and far.length() < left.length() * 0.85)
	capture.clear_buffer()
	await create_timer(0.30).timeout
	var cutoff := capture.get_frames_available()
	_key(KEY_ESCAPE)
	assert(peer.frames[-1].type == "voice.cancel" and sheep.input.speaking_envelope == 0)
	await create_timer(0.26).timeout
	var mix := capture.get_buffer(capture.get_frames_available())
	var last := -1
	var gap := 0
	for i in mix.size():
		if mix[i].length() > 0.0001:
			if last >= 0 and i < cutoff:
				gap = maxi(gap, i - last - 1)
			last = i
	assert(gap < 0.002 * AudioServer.get_mix_rate(), "Silent frames inside tone: %d" % gap)
	var tail := (last - cutoff) * 1000 / AudioServer.get_mix_rate()
	assert(last > 0 and tail <= 100 and tail > -50)
	eye.transform = head
	await _early_mix(session)
	await _replay_mix(session)
	await _helper_mix(session)
	agents.erase("h")
	session.mirror.changed.emit()
	await _same_floor_promotion_mix(session)
	loader.user.transform = start
	eye.transform = head


func _early_mix(session: SessionState) -> void:
	var voice := controls.gaze_voice
	var speaker := voice.speaker
	var status := voice.get_node("VoiceStatus") as Label
	var sheep := loader.binder.stations[1].cues.actor as Sheep
	var lead: Dictionary = session.mirror.agents.a
	lead.attention = "working"
	session.mirror.changed.emit()
	for ending: String in ["error", "silent error", "final", "nothing", "escape", "talk"]:
		# _take ends the reply. Before the next update, say that more is on its way.
		var reply := _take("a", true, 1)
		reply.more = true
		peer.frames.clear()
		peer.received.emit(reply)
		await _levels("early answer")
		assert(sheep.input.speaking_envelope > 0.1 and "replying" in status.text)
		if ending.ends_with("error"):
			# The final message fails partway while the early answer still plays.
			var failed := reply.merged({"sentence_id":12, "text":"All done.", "final":false, "more":false}, true)
			peer.received.emit(failed)
			if ending == "error":
				peer.pcm.emit(_tone(12, 1).slice(0, 16 + 9600))
			failed.merge({"final":true, "error":"Voice unavailable"}, true)
			peer.received.emit(failed)
			assert(speaker.queue.size() == (2 if ending == "error" else 1) and peer.frames.is_empty(), "a failed final doesn't cut off queued audio")
			var began := Time.get_ticks_msec()
			while speaker.queue and Time.get_ticks_msec() - began < 3000:
				await process_frame
			voice.update(true, 0)
			assert(peer.frames[-1].type == "voice.cancel" and "Voice unavailable" in status.text)
			continue
		while speaker.queue:
			voice.update(true, 0)
			assert(status.visible, "the label stays while the early answer plays")
			await process_frame
		voice.update(true, 0)
		assert(status.visible and sheep.input.speaking_envelope == 0, "a gap between sentences doesn't flicker")
		match ending:
			"final":
				# A slow next sentence of the same reply keeps the label.
				var gap := Time.get_ticks_msec()
				while Time.get_ticks_msec() - gap < 1800:
					await process_frame
					voice.update(true, 0)
				assert(status.visible, "the label stays between sentences")
				var pause := reply.merged({"sentence_id":13, "text":""}, true)
				peer.received.emit(pause)
				gap = Time.get_ticks_msec()
				while status.visible and Time.get_ticks_msec() - gap < 3000:
					await process_frame
					voice.update(true, 0)
				assert(not status.visible and Time.get_ticks_msec() - gap > 1000, "the label clears while the agent works")
				assert(peer.frames.is_empty(), "the take stays open during the gap")
				reply.merge({"sentence_id":12, "text":"All done.", "final":false, "more":false}, true)
				peer.received.emit(reply)
				peer.pcm.emit(_tone(12, 1))
				reply.final = true
				peer.received.emit(reply)
				assert(status.visible and "replying" in status.text)
				var levels := await _levels("final after early answer")
				assert(levels.length() > 0.05, "the final message plays in the same take")
				while speaker.queue:
					await process_frame
			"nothing":
				peer.received.emit({"type":"voice.reply.text", "agent_key":"a", "confirm_id":reply.confirm_id,
					"sentence_id":12, "text":"", "final":true, "error":""})
				assert(speaker.queue.is_empty(), "an empty end has nothing to play")
			"escape":
				_key(KEY_ESCAPE)
			"talk":
				loader.user.position = controls._people.a.approach
				controls.walk.eye.look_at(controls._people.a.bounds.get_center())
				_key(KEY_V)
				assert(peer.frames[0].type == "voice.cancel" and peer.frames[1].type == "talk.begin")
				assert(voice.mic.recording)
				peer.frames.clear()
				peer.received.emit(reply)
				assert(speaker.queue.is_empty(), "a new V drops the rest of the old take")
				_key(KEY_ESCAPE)
		voice.update(true, 0)
		assert(peer.frames[-1].type == "voice.cancel" and not status.visible, "the take closes after " + ending)
		peer.frames.clear()
		peer.received.emit(reply)
		assert(speaker.queue.is_empty(), "a closed take takes no more")
	lead.attention = "idle"
	session.mirror.changed.emit()


func _replay_mix(session: SessionState) -> void:
	var eye := controls.walk.eye
	var agents := session.mirror.agents
	var machine: Dictionary = session.mirror.machines.m
	var lead: Dictionary = agents.a
	var target: Desktop.Target = controls._people["a"]
	loader.user.position = target.approach
	eye.look_at(target.bounds.get_center())
	# Replay works even on a watch-only machine without dictate or while blocked.
	machine.drive = false
	lead.capabilities.dictate = false
	lead.pendingPrompt = true
	lead.attention = "done"
	lead.finish = {"pc":"m", "pane":"p", "epoch":"e", "id":7}
	lead.finishSeen = false
	session.mirror.changed.emit()
	session.comfort.change("voice", 0)
	peer.frames.clear()
	_key(KEY_R)
	assert(peer.frames.is_empty(), "muted replay does not request speech or share seen")
	var status := controls.gaze_voice.get_node("VoiceStatus") as Label
	assert(status.visible and "muted" in status.text.to_lower())
	session.comfort.change("voice", 100)
	_key(KEY_R)
	var req: Dictionary = peer.frames[0]
	assert(req.type == "speech.replay" and req.agent_key == "a" and req.stamp == "test" and str(req.confirm_id).begins_with("replay-"))
	assert(peer.frames.any(func(f: Dictionary) -> bool: return f.get("type") == "seen.share" and f.get("agent_key") == "a"),
		"starting replay marks a finished lead seen")
	assert(status.visible and "Reading" in status.text)
	var reply := {"type":"voice.reply.text", "agent_key":"a", "confirm_id":req.confirm_id,
		"sentence_id":41, "text":"Replaying the latest answer.", "final":false}
	peer.received.emit(reply)
	peer.pcm.emit(_tone(41, 3))
	reply.final = true
	peer.received.emit(reply)
	var levels := await _levels("replay lead")
	var sheep := loader.binder.stations[1].cues.actor as Sheep
	assert(levels.length() > 0.05 and sheep.input.speaking_envelope > 0.1, "R replays spatially with mouth motion")
	_key(KEY_R)
	assert(peer.frames[-1].type == "voice.cancel" and sheep.input.speaking_envelope == 0, "second R stops replay")
	# Error frame surfaces clearly.
	peer.frames.clear()
	_key(KEY_R)
	var empty_req: Dictionary = peer.frames[0]
	assert(empty_req.type == "speech.replay")
	peer.received.emit({"type":"voice.reply.text", "agent_key":"a", "confirm_id":empty_req.confirm_id,
		"sentence_id":42, "text":"", "final":true, "error":"No reply to play."})
	assert(status.visible and status.text == "No reply to play.")
	# Helper miniature replay animates its mouth, stops on Esc, and never shares seen.
	var helper_target: Desktop.Target = controls._people["h"]
	loader.user.position = helper_target.approach
	eye.look_at(helper_target.bounds.get_center())
	peer.frames.clear()
	_key(KEY_R)
	var helper_req: Dictionary = peer.frames[-1]
	assert(helper_req.type == "speech.replay" and helper_req.agent_key == "h")
	assert(not peer.frames.any(func(f: Dictionary) -> bool: return f.get("type") == "seen.share"), "helper replay never shares seen")
	var mini := loader.binder.stations[1].team.targets()["h"]
	var mouth := mini.get_node("Head/Mouth") as MeshInstance3D
	var rest := mouth.transform
	var helper_reply := {"type":"voice.reply.text", "agent_key":"h", "confirm_id":helper_req.confirm_id,
		"sentence_id":43, "text":"Helper replay.", "final":false}
	peer.received.emit(helper_reply)
	peer.pcm.emit(_tone(43, 3))
	helper_reply.final = true
	peer.received.emit(helper_reply)
	var helper_levels := await _levels("replay helper")
	assert(helper_levels.length() > 0.05 and not mouth.transform.is_equal_approx(rest), "R animates helper mouth")
	_key(KEY_ESCAPE)
	assert(peer.frames[-1].type == "voice.cancel" and mouth.transform.is_equal_approx(rest), "Esc stops helper replay")
	machine.drive = true
	lead.capabilities.dictate = true
	lead.pendingPrompt = false
	session.mirror.changed.emit()
	# Roaming V on an unseen finished lead also shares a seen receipt.
	loader.user.position = target.approach
	eye.look_at(target.bounds.get_center())
	peer.frames.clear()
	_key(KEY_V)
	assert(peer.frames[0].type == "talk.begin" and peer.frames[0].agent_key == "a")
	assert(peer.frames.any(func(f: Dictionary) -> bool: return f.get("type") == "seen.share" and f.get("agent_key") == "a"),
		"starting roaming talk marks a finished lead seen")
	_key(KEY_ESCAPE)
	lead.attention = "idle"
	lead.erase("finish")
	lead.erase("finishSeen")
	peer.frames.clear()
	session.mirror.changed.emit()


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
	var mouth := mini.get_node("Head/Mouth") as MeshInstance3D
	var rest := mouth.transform
	var resting_mesh := mouth.mesh
	var helper := await _levels("helper")
	assert(not mouth.transform.is_equal_approx(rest), "V animates the selected helper")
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
	mouth = next_mini.get_node("Head/Mouth") as MeshInstance3D
	var after_promote := await _levels("helper promoted")
	assert(not mouth.transform.is_equal_approx(rest), "the new helper takes over speech")
	assert(after_promote.length() > 0.05 and after_promote.x > 1.25 * after_promote.y)
	next_mini.position.x += 2
	var moved_promoted := await _levels("helper promoted moved")
	assert(moved_promoted.y > 1.25 * moved_promoted.x)
	_key(KEY_ESCAPE)
	assert(peer.frames[-1].type == "voice.cancel")
	assert(mouth.mesh == resting_mesh and mouth.transform.is_equal_approx(rest), "Esc restores the mouth")
	# Restore unbound key and verify pre-receipt promotion preserves the take while still waiting for voice.end.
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
	assert(next_mini.call(&"is_preparing"), "pre-receipt helper promotion keeps preparing active")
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
	_take("h", true, 1)
	mouth = mini.get_node("Head/Mouth") as MeshInstance3D
	await _levels("helper short reply")
	assert(not mouth.transform.is_equal_approx(rest))
	while not controls.gaze_voice.speaker.queue.is_empty():
		await process_frame
	assert(mouth.mesh == resting_mesh and mouth.transform.is_equal_approx(rest), "queue drain restores the mouth")
	# A model swap frees the original miniature without changing its identity.
	_take("h")
	agents.h.species = "penguin"
	session.mirror.changed.emit()
	assert(not is_instance_valid(mini))
	var lost := await _levels("source freed before playback")
	assert(lost.length() < 0.0001 and peer.frames[-1].type == "voice.cancel")
	assert(not controls.gaze_voice.speaker.playing and controls.gaze_voice.speaker.queue.is_empty())


func _preview_settings(session: SessionState) -> void:
	_key(KEY_Q, true)
	assert(not controls.walk.seated)
	var machine: Dictionary = session.mirror.machines.m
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
	assert(not card._bindings.replay.is_visible_in_tree())
	roam.button_pressed = true
	await process_frame
	assert(card._bindings.talk.is_visible_in_tree() and card._bindings.talk.text == "V")
	assert(card._bindings.replay.is_visible_in_tree() and card._bindings.replay.text == "R")
	assert(card._bindings.dismiss.text == "X")
	await _shot("controls-roaming")
	if not shots.is_empty():
		for action: String in ["talk", "replay", "dismiss"]:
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
	assert(dictate.is_visible_in_tree() and dictate.text == "Ctrl+Shift+Space")
	assert(not card.find_child("SpokenReplies", true, false))
	await _shot("controls-desk")
	desk.button_pressed = false
	assert(card._voices_fold.is_visible_in_tree() and card._previews.size() == 21)
	assert(not card._previews.vera.is_visible_in_tree(), "settings start with Voices collapsed")
	var disclosure := card.find_child("VoicesDisclosure", true, false) as Button
	card._list.ensure_control_visible(disclosure)
	await _shot("settings")
	disclosure.button_pressed = true
	await _voice_setup()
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
	assert(card._previews.vera.text == "Stop")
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
	card.show()
	disclosure.button_pressed = true
	card._previews.george.pressed.emit()
	peer.receive({"v":1, "type":"link.state", "state":"reconnecting"})
	machine.freshness = "stale"
	session.mirror.changed.emit()
	assert(card._previews.george.is_visible_in_tree() and card._preview.voice == "george", "a preview outlives the Ovis host")
	peer.state = Peer.State.RECONNECTING
	assert(card._voices_fold.is_visible_in_tree() and not card._voice_library.is_visible_in_tree() and card._preview.voice.is_empty(), "a preview needs the companion")
	peer.state = Peer.State.READY
	assert(card._previews.george.is_visible_in_tree())
	peer.receive({"v":1, "type":"link.state", "state":"connected"})
	machine.freshness = "live"
	machine.erase("speech")
	session.mirror.changed.emit()
	assert(card._voices_fold.is_visible_in_tree(), "Voices needs no live machine")
	roam.button_pressed = true
	desk.button_pressed = true
	assert(card._bindings.talk.is_visible_in_tree() and card._bindings.replay.is_visible_in_tree(), "V and R show without voices")
	assert(dictate.is_visible_in_tree(), "seated dictation can work without spoken replies")
	var caps: Dictionary = session.mirror.agents.a.capabilities
	caps.erase("dictate")
	session.mirror.changed.emit()
	assert(not dictate.is_visible_in_tree() and card._bindings.dismiss.is_visible_in_tree())
	await process_frame
	card._list.ensure_control_visible(card._bindings.dismiss)
	await _shot("vanilla-settings")


func _setup_hints() -> void:
	var status := controls.gaze_voice.get_node("VoiceStatus") as Label
	for step: Dictionary in [{"state":"absent"}, {"state":"installing"}, {"state":"unsupported"}, {"state":"installed", "dictation_missing":"off"}]:
		var caps: Dictionary = peer.mirror.agents.a.capabilities
		caps.dictate = false
		peer.receive({"v":1, "type":"voices.status", "received":0, "total":1}.merged(step))
		_key(KEY_V)
		assert(status.visible and not controls.gaze_voice.mic.recording)
		await process_frame
		assert(shots.is_empty() or root.get_visible_rect().encloses(status.get_global_rect()), "the hint fits the screen")
		await _shot("hint-" + str(step.state))
		caps.dictate = true


# Shows every step of turning voices on, laid out for real, and ends with them installed.
func _voice_setup() -> void:
	var total := 361099135
	for step: Dictionary in [{}, {"state":"installing"}, {"state":"installing", "received":124000000}, {"error":"network"}, {"error":"checksum"},
			{"error":"disk-full"}, {"error":"failed"}, {"state":"unsupported"}, {"state":"installed", "error":"remove-failed"}, {"state":"installed"}]:
		peer.receive({"v":1, "type":"voices.status", "state":"absent", "received":0, "total":total}.merged(step, true))
		await process_frame
		await process_frame
		var last: Control = card._voice_note
		if card._voice_action.visible:
			last = card._voice_action
			assert(card._voices_fold.find_valid_focus_neighbor(SIDE_BOTTOM) == last, "the D-pad reaches the button")
		elif step.get("state") == "installed":
			last = card._voice_remove
			var next: Control = card._voices_fold
			while next and next != last:
				next = next.find_valid_focus_neighbor(SIDE_BOTTOM)
			assert(next == last, "the D-pad reaches Remove voices")
		card._list.ensure_control_visible(last)
		await process_frame
		assert(card._list.get_global_rect().encloses(last.get_global_rect()), "the step fits the card")
		await _shot("voices-" + "-".join(step.values().map(func(value: Variant) -> String: return str(value))))
	card._voice_remove.grab_focus()
	card._voice_remove.pressed.emit()
	await process_frame
	await process_frame
	assert(card._voice_keep.find_valid_focus_neighbor(SIDE_RIGHT) == card._voice_delete, "the D-pad reaches both answers")
	card._list.ensure_control_visible(card._voice_confirm)
	await _shot("voices-remove")
	card._voice_keep.pressed.emit()
	card._list.scroll_vertical = 0
	card._voices_fold.button_pressed = false
	card._voices_fold.button_pressed = true
