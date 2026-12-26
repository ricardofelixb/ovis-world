extends "res://tests/case.gd"

const Voice = preload("res://core/interaction/gaze_voice.gd")
const Peer = preload("res://tests/cards/test_desk.gd").Peer
const Room = preload("res://worlds/meridian/meridian.tscn")

var session := Voice.SessionState.new()
var peer := Peer.new()
var binder := Voice.Binder.new()
var talk := Voice.new()
var status: Label


func _mount() -> void:
	var room := Room.instantiate() as Node3D
	(Engine.get_main_loop() as SceneTree).root.add_child(session)
	session.add_child(room)
	session.link = peer
	peer.state = Peer.State.READY
	peer.host_state = "connected"
	room.add_child(binder)
	binder.mount(session, room, "")
	session.mirror.apply({"type":"world.snapshot", "rev":1,
		"machines":{"m1":{"name":"Sky", "state":"connected", "freshness":"live", "drive":true, "speech":true},
			"m2":{"name":"West", "state":"connected", "freshness":"live"}},
		"agents":{"a":{"key":"a", "label":"Alba", "machineId":"m1", "workspaceId":"w", "terminalId":"t",
			"paneId":"p", "agentKind":"pi", "freshness":"live", "previewStamp":"one", "target":{"binding":"session"},
			"capabilities":{"dictate":true, "speak":true}}}})
	session.add_child(talk)
	talk.setup(session, binder)
	talk.mic.stream = null
	status = talk.get_node("VoiceStatus")


func _press(code: Key) -> void:
	var key := InputEventKey.new()
	key.keycode = code
	key.pressed = true
	check(talk.handle(key, "a"), "voice handles " + key.as_text())


func _submit() -> void:
	_press(KEY_V)
	var samples := PackedVector2Array()
	samples.resize(4000)
	talk.mic.feed(samples, 16000)
	_press(KEY_V)
	check(not talk.mic.recording and status.visible and "Transcribing" in status.text, "second V submits the recording")


func _end() -> void:
	peer.received.emit({"type":"voice.end", "clip_id":peer.clips[-1], "error":""})


func _cancelled() -> bool:
	return peer.frames.any(func(frame: Dictionary) -> bool: return frame.type == "voice.cancel")


func test_fade_hides_submission_until_roaming_resumes() -> void:
	_mount()
	_submit()
	talk.update(false, 0)
	check(not _cancelled() and not status.visible, "a fade or menu hides the status without cancelling transcription")
	talk.update(true, 0)
	check(status.visible and "Transcribing" in status.text, "returning to roaming restores pending status")
	_end()
	check(not _cancelled() and status.text.begins_with("Sent to Alba"), "same-floor delivery still accepts the receipt")
	talk.update(false, 0)
	check(_cancelled() and not status.visible, "leaving roaming stops a spoken reply")
	session.free()


func test_recording_focus_and_escape_still_cancel() -> void:
	_mount()
	_press(KEY_V)
	check(talk.mic.recording, "first V records")
	talk.update(false, 0)
	check(_cancelled() and not talk.mic.recording and peer.clips.is_empty(), "leaving roaming discards an open mic")
	peer.frames.clear()
	_submit()
	_press(KEY_ESCAPE)
	check(_cancelled() and not status.visible, "Esc cancels a submitted clip")
	peer.frames.clear()
	_submit()
	talk.update(false, 0)
	peer.frames.clear()
	session.focused_agent_key = "a"
	talk.update(false, 0)
	check(_cancelled() and not status.visible, "terminal focus cancels even a hidden submission")
	session.free()


func _check_silent_delivery() -> void:
	check(not _cancelled() and not talk.speaker.roaming_source, "lose the actor without cancelling the submission")
	_end()
	check(not _cancelled() and status.text == "Sent to Alba", "receipt completes without requesting a reply or cancelling")
	var escape := InputEventKey.new()
	escape.keycode = KEY_ESCAPE
	escape.pressed = true
	check(not talk.handle(escape, ""), "the completed clip no longer captures Esc")


func test_travel_detaches_speech_but_keeps_the_original_recipient() -> void:
	_mount()
	_submit()
	check(talk.speaker.roaming_source != null, "the original desk has a spatial speaker")
	binder.travel(2)
	check(binder.current_floor == 2 and binder.identity("a").is_empty(), "the original desk is off-floor")
	_check_silent_delivery()
	session.free()


func test_losing_the_speaker_during_submission_does_not_cancel() -> void:
	_mount()
	_submit()
	talk.speaker.source_lost.emit()
	_check_silent_delivery()
	session.free()


func test_unbound_promotion_survives_while_away() -> void:
	_mount()
	var agents := session.mirror.agents
	var row: Dictionary = agents.a
	row.target = null
	session.mirror.changed.emit()
	_submit()
	binder.travel(2)
	agents["conv:m1:alba"] = row.merged({"key":"conv:m1:alba", "previewStamp":"confirmed", "target":{"binding":"new"}}, true)
	agents.erase("a")
	session.mirror.changed.emit()
	binder.travel(1)
	check(not _cancelled(), "returning to the promoted desk keeps the original take")
	_end()
	check(not _cancelled() and status.text == "Sent to Alba", "the promoted recipient accepts the original receipt")
	session.free()


func test_off_floor_changes_still_cancel() -> void:
	_mount()
	var row: Dictionary = session.mirror.agents.a
	for change: Dictionary in [{"terminalId":"other"}, {"previewStamp":"other"}, {"target":{"binding":"other"}},
			{"refusal":"blocked"}, {"freshness":"away"}]:
		_submit()
		binder.travel(2)
		peer.frames.clear()
		var field: String = change.keys()[0]
		var original: Variant = row.get(field)
		row[field] = change[field]
		session.mirror.changed.emit()
		check(_cancelled(), "off-floor change cancels: " + field)
		row[field] = original
		binder.travel(1)
	session.free()


func _voices(fields: Dictionary) -> void:
	peer.receive({"v":1, "type":"voices.status", "state":"installed", "received":0, "total":361099135}.merged(fields, true))


func test_v_and_r_say_why_they_cannot_work_yet() -> void:
	_mount()
	var machine: Dictionary = session.mirror.machines.m1
	var caps: Dictionary = session.mirror.agents.a.capabilities
	machine.erase("speech")
	caps.speak = false
	peer.frames.clear()
	for step: Array in [["absent", "Settings → Voices"], ["installing", "still downloading"], ["unsupported", "can't run"]]:
		_voices({"state":step[0]})
		for key: Key in [KEY_V, KEY_R]:
			var expected: String = step[1]
			_press(key)
			check(status.visible and expected in status.text, "%s while %s: %s" % [OS.get_keycode_string(key), step[0], status.text])
			check(not talk._timeout.is_stopped(), "the hint is short")
			status.hide()
	check(peer.frames.is_empty() and not talk.mic.recording, "V and R never download, record or send")
	session.free()


func test_v_says_which_speech_to_text_is_missing() -> void:
	_mount()
	var caps: Dictionary = session.mirror.agents.a.capabilities
	caps.dictate = false
	peer.frames.clear()
	for step: Array in [["local", "isn't installed on this PC"], ["host", "isn't set up in Ovis"], ["off", "turned off"]]:
		_voices({"dictation_missing":step[0]})
		_press(KEY_V)
		var expected: String = step[1]
		check(status.visible and expected in status.text and "README" in status.text, "V names it: " + status.text)
	check(peer.frames.is_empty() and not talk.mic.recording, "nothing is recorded")
	_press(KEY_R)
	check(str(peer.frames[-1].type) == "speech.replay", "R needs no speech to text")
	session.free()


func test_roaming_v_shows_30s_countdown_and_cancels_on_timeout() -> void:
	_mount()
	_press(KEY_V)
	check(talk.mic.recording and "Alba listening" in status.text and "left" not in status.text, "initial listening banner has no countdown")
	var samples := PackedVector2Array()
	samples.resize(4000)
	talk.mic.feed(samples, 16000)
	talk.mic._deadline = Time.get_ticks_msec() + 29500
	talk.mic._process(0.016)
	check(talk.mic.recording and "Alba listening · 30s left" in status.text and "V send" in status.text and "Esc cancel" in status.text,
		"roaming V banner shows 30s countdown: " + status.text)
	talk.mic._deadline = Time.get_ticks_msec() + 4500
	talk.mic._process(0.016)
	check("Alba listening · 5s left" in status.text, "roaming V banner updates countdown: " + status.text)
	talk.mic._deadline = Time.get_ticks_msec() - 1
	talk.mic._process(0.016)
	check(not talk.mic.recording and _cancelled() and peer.clips.is_empty() and status.text == "Recording timed out. Not sent.",
		"roaming V cancels and discards on timeout: " + status.text)
	session.free()
