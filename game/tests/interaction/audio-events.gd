extends "res://tests/interaction/audio_fixture.gd"

const Atmosphere = preload("res://worlds/meridian/atmosphere.gd")
const Loader = preload("res://core/world_loader.gd")
const Fixture = preload("speech-interrupt.gd")
var _closing_bed: WeakRef


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	if Engine.get_write_movie_path().is_empty():
		await _check_direct_exit()
		await _check_retiring_replies()
	events.clear() # Earlier lifecycles can finish opening during the mix checks.
	start()
	controls.set_physics_process(false)
	controls.advance(2.3)
	controls.advance(1.5)
	assert(events == ["lift_chime"])
	assert("[Lift chime]" in controls.feedback._caption.text)
	_check_playback()
	_check_reply_zones()
	events.clear()
	update("a", {"changedAt":1})
	assert(events.is_empty(), "idle, snapshots and ages must be silent")
	update("a", {"needsYou":true, "paneName":"Studio p5"})
	assert(events == ["split_flap", "attention_bell"])
	assert("[bell] Studio p5 needs you" in controls.feedback._caption.text)
	update("a", {"needsYou":true})
	update("a", {"needsYou":false})
	update("a", {"needsYou":true})
	update("b", {"needsYou":true})
	assert(events.count("attention_bell") == 2 and events.count("split_flap") == 4)
	assert("[bell] B needs you" in controls.feedback._caption.text)
	update("b", {"needsYou":false, "attention":"done", "finish":{"turn":1}, "finishSeen":true})
	assert(not events.has("completion_chirp"))
	update("a", {"needsYou":false, "attention":"done", "finish":{"turn":1}})
	assert("[chirp] Studio p5 finished" in controls.feedback._caption.text)
	update("a", {"changedAt":2})
	update("a", {"attention":"working", "finish":null})
	update("a", {"attention":"done", "finish":{"turn":1}})
	assert(events.count("completion_chirp") == 1, "repeated finish identity")
	update("a", {"attention":"working", "finish":null})
	update("a", {"attention":"done"})
	assert(events.count("completion_chirp") == 2, "done-unseen without a finish receipt")
	update("a", {"attention":"working"})
	events.clear()
	controls.walk.body.position = Vector3(5, 0, -2)
	session.focus("a")
	assert(controls.audio.desk_for_agent.call("a") == room.get_node("desk_slot_reading_room/HeroDesk"))
	var cell := {"text":"", "width":1, "fg":null, "bg":null, "flags":0}
	var blank := []
	var output := []
	for glyph in "New results arrived":
		blank.append(cell)
		output.append(cell.merged({"text":glyph}, true))
	var grid := {"v":1, "type":"desk.terminal.grid", "agent_key":"a", "seq":1,
		"rows":1, "cols":blank.size(), "cells":blank}
	var delta := {"v":1, "type":"desk.terminal.rows", "agent_key":"a", "seq":2,
		"rows":[{"index":0, "cells":output}]}
	session.link.receive(grid)
	session.link.receive(delta.merged({"agent_key":"b"}, true))
	assert(events.is_empty())
	session.link.receive(delta)
	session.link.receive(delta)
	assert(events.size() == 1 and events[0].begins_with("key_"))
	update("b", {"attention":"working"})
	events.clear()
	session.link.receive({"v":1, "type":"desk.terminal.status", "agent_key":"a",
		"next_agent_key":"b", "message":"Session changed"})
	assert(session.focused_agent_key.is_empty())
	session.link.receive(delta.merged({"agent_key":"b"}, true))
	assert(events.is_empty(), "no audio from an unselected replacement")
	session.focus("b")
	session.link.receive(grid.merged({"agent_key":"b"}, true))
	assert(events.is_empty(), "handoff grid")
	session.link.receive(delta.merged({"agent_key":"b"}, true))
	assert(events.size() == 1 and events[0].begins_with("key_"), "fresh sequence after handoff")
	session.link.receive({"v":1, "type":"link.state", "state":"reconnecting"})
	update("a", {"needsYou":true})
	assert(events.size() == 1, "stale activity")
	_check_world_switch()
	# Exercise a real mix on Dummy even in the non-rendering test runner.
	var bed := await _active_bed()
	_closing_bed = weakref(bed.get_stream_playback())
	root.close_requested.emit()
	root.close_requested.emit()


func _finalize() -> void:
	assert(_closing_bed and not _closing_bed.get_ref(), "window closed before the mix released the bed")


func _active_bed() -> AudioStreamPlayer3D:
	var bed := room.find_child("room_hvac", true, false) as AudioStreamPlayer3D
	if not bed.has_stream_playback():
		bed.play()
	await physics_frame
	await physics_frame
	assert(bed.playing)
	return bed


# A frame-limited run tears down the tree without emitting close_requested.
func _mix_on_removal(main: Node) -> bool:
	var start_usec := Time.get_ticks_usec()
	root.remove_child(main)
	return AudioServer.get_time_since_last_mix() * 1000000 <= Time.get_ticks_usec() - start_usec


func _check_finish_audio() -> void:
	var peer := session.link as Fixture.Peer
	var lead := {"key":"a", "machineId":"pc", "freshness":"live", "attention":"working", "paneName":"Atlas",
		"previewStamp":"session", "capabilities":{"reply_final":true}}
	peer.receive({"v":1, "type":"world.snapshot", "rev":2, "machines":{"pc":{"state":"connected", "freshness":"live"}},
		"agents":{"a":lead, "b":lead.merged({"key":"b", "paneName":"Beryl"}, true)}})
	var card := controls.notice.get_node("Card") as Control
	var reply := card.get_node("Reply") as Label
	var caption := controls.feedback._caption
	events.clear()
	update("a", {"attention":"done"})
	controls._binder._poll_previews(10000)
	var read: Dictionary = peer.frames.filter(func(f: Dictionary) -> bool: return f.type == "desk.preview.read")[0]
	assert(read.agent_key == "a" and not card.visible and not events.has("completion_chirp") and not "[chirp]" in caption.text)
	controls.notice.advance(1.0)
	peer.receive({"v":1, "type":"desk.preview", "agent_key":"a", "id":read.id, "text":"Ready", "final":true})
	assert(card.visible and reply.visible and reply.text == "Ready" and events.count("completion_chirp") == 1)
	assert("[chirp] Atlas finished" in caption.text)
	update("b", {"needsYou":true})
	assert(events.has("attention_bell") and not reply.visible)
	controls.notice.advance(controls.notice.HOLD)
	assert(reply.visible and events.count("completion_chirp") == 1, "resume without repeating completion audio")
	update("a", {"finish":{"id":2}})
	assert(not card.visible and events.count("completion_chirp") == 1)
	controls.notice.advance(5.5)
	assert(card.visible and not reply.visible and events.count("completion_chirp") == 2, "timeout chirps once")


func _check_direct_exit() -> void:
	start()
	_check_finish_audio()
	var main := root.get_node("Main")
	var bed := await _active_bed()
	var mixed := _mix_on_removal(main)
	var stopped := not bed.has_stream_playback()
	main.free()
	assert(stopped and mixed, "direct exit must stop the bed and finish a mix")


func _finish_reply(id: int) -> AudioStreamPlayback:
	var speaker := controls.gaze_voice.speaker
	var frame := {"sentence_id":id, "text":"Reply", "final":false}
	speaker.sentence(frame)
	var packet := PackedByteArray()
	packet.resize(16 + 960)
	packet.encode_u32(0, 1)
	packet.encode_u32(4, id)
	packet.encode_u32(12, 2)
	speaker.chunk(packet)
	while not speaker.has_stream_playback():
		await process_frame
	await physics_frame
	await physics_frame
	var playback := speaker.get_stream_playback()
	var reply := AudioServer.get_bus_index(&"Reply")
	assert(AudioServer.get_bus_volume_linear(reply) == 1.0, "each sentence reopens Reply")
	frame.final = true
	speaker.sentence(frame)
	while not speaker.queue.is_empty():
		await process_frame
	assert(not speaker.has_stream_playback(), "reply must finish naturally")
	assert(is_zero_approx(AudioServer.get_bus_volume_linear(reply)), "no room tail after a reply")
	return playback


func _check_retiring_replies() -> void:
	start()
	var main := root.get_node("Main")
	var speaker := controls.gaze_voice.speaker
	speaker.roaming_source = weakref(room)
	# Keep the first playback alive longer than the second, as a late mixer would.
	var first := await _finish_reply(1)
	var last: WeakRef = weakref(await _finish_reply(2))
	session.reduced_motion = true
	(room.get_parent() as Loader).switch_to(&"testbench")
	while is_instance_valid(speaker) or last.get_ref():
		await process_frame
	var mixed := _mix_on_removal(main)
	main.free()
	assert(first and mixed, "direct exit missed an earlier reply after world removal")


func _check_world_switch() -> void:
	session.link.receive({"v":1, "type":"link.state", "state":"connected"})
	session.reduced_motion = true
	var loader := room.get_parent() as Loader
	loader.switch_to(&"testbench")
	assert(not room.is_inside_tree())
	# A patch can arrive after removal but before the old room is freed.
	events.clear()
	update("b", {"attention":"done", "finish":{"turn":2}, "finishSeen":false})
	assert(events.is_empty(), "the previous room must not play or caption new cues")
	session.focused_agent_key = ""
	loader.switch_to(&"meridian")
	room = loader.world


func _check_reply_zones() -> void:
	var speaker := controls.gaze_voice.speaker
	var reverb := AudioServer.get_bus_effect(AudioServer.get_bus_index(&"Reply"), 1) as AudioEffectReverb
	var eye := controls.walk.eye
	var start_pose := eye.global_transform
	speaker.sentence({"sentence_id":1, "text":"Test.", "final":false})
	var wet: Array[float] = []
	for zone: String in ["sound_zone_board", "sound_zone_lobby"]:
		var anchor := room.get_node(zone) as Node3D
		speaker.roaming_source = weakref(anchor)
		eye.global_position = anchor.global_position + Vector3.BACK * 5.0
		speaker._process(1.0)
		wet.append(reverb.wet)
	speaker.interrupt()
	speaker.roaming_source = null
	eye.global_transform = start_pose
	assert(wet[1] > wet[0], "equal-distance speech reflects more in the lobby than at the board")
	assert((speaker.area_mask & controls.audio.SOUND_LAYER) == 0, "never send replies through Ambience")


func _check_playback() -> void:
	controls.walk.footstep.emit("oak")
	controls.feedback.hover()
	var sky := room.get_node("Atmosphere") as Atmosphere
	sky.weather.lightning.emit()
	controls.audio._process(841) # Beyond the longest train interval.
	var rendering := DisplayServer.get_name() != "headless" or not Engine.get_write_movie_path().is_empty()
	for player: AudioStreamPlayer3D in controls.audio.find_children("*", "AudioStreamPlayer3D", false, false):
		var triggered := player.bus in [&"Ambience", &"Glass"] or player.name == &"lift_chime"
		assert(player.has_stream_playback() == (rendering and triggered), str(player.name))
	assert(controls.feedback._hover.has_stream_playback() == rendering, "hover playback")
	assert(not controls.feedback._click.has_stream_playback(), "click stays separate from footsteps")
	assert(controls.feedback.footsteps.active_playback_count() == (1 if rendering else 0),
		"footstep playback uses one pooled voice")
