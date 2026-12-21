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
