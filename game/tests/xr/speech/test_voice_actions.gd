extends "res://tests/case.gd"

const Actions = preload("res://xr/speech/voice_actions.gd")
const Voice = preload("res://core/interaction/gaze_voice.gd")
const Desk = preload("res://core/terminal/desk_input.gd")
const Peer = preload("res://tests/cards/test_desk.gd").Peer
const Room = preload("res://worlds/meridian/meridian.tscn")

class Simulated extends Actions:
	var input := "WiVRn microphone"
	var now := 0

	func input_device() -> String:
		return input

	func now_ms() -> int:
		return now

var session := Voice.SessionState.new()
var peer := Peer.new()
var binder := Voice.Binder.new()
var gaze := Voice.new()
var desk := Desk.new()
var actions: Simulated
var frame := Actions.Frame.new()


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
		"machines":{"m":{"name":"Sky", "state":"connected", "freshness":"live", "drive":true, "speech":true}},
		"agents":{"a":{"key":"a", "label":"Alba", "machineId":"m", "workspaceId":"w", "terminalId":"t",
			"paneId":"p", "agentKind":"pi", "freshness":"live", "previewStamp":"one", "target":{"binding":"session"},
			"capabilities":{"dictate":true, "speak":true}}}})
	session.add_child(gaze)
	gaze.setup(session, binder)
	gaze.mic.stream = null
	session.add_child(desk)
	desk.setup(session)
	desk.mic.stream = null
	actions = Simulated.new(session, gaze, desk)
	frame.target = "a"
	frame.focused = true
	frame.tracked = true
	frame.indicator_visible = true
	frame.mic_permitted = true
	actions.update(frame)
	peer.frames.clear()


func _hold() -> void:
	frame.talk = true
	actions.update(frame)
	var samples := PackedVector2Array()
	samples.resize(4000)
	samples.fill(Vector2.ONE)
	var mic := desk.mic if frame.seated else gaze.mic
	mic.feed(samples, 16000)


func _release() -> void:
	frame.talk = false
	actions.update(frame)


func test_hold_keeps_one_local_clip_until_cancel_or_expiry() -> void:
	_mount()
	_hold()
	check(actions.mic_active and gaze.mic.recording and actions.recipient == "Alba", "hold records for the displayed recipient")
	_release()
	check(not gaze.mic.recording and actions.confirmation == Actions.Confirmation.SEND, "release stops without sending")
	check(actions.can_cancel and actions.can_send and actions.recipient == "Alba", "show a named choice")
	_hold()
	check(not gaze.mic.recording and actions.can_send, "a second hold cannot replace a pending clip")
	_release()
	frame.cancel = true
	actions.update(frame)
	check(not actions.can_cancel and not actions.can_send, "cancel discards the pending clip")
	frame.cancel = false
	actions.update(frame)
	_hold()
	_release()
	actions.now += Actions.PENDING_MS
	actions.update(frame)
	check(not actions.can_send and "expired" in actions.status, "a pending clip expires without input")
	check(peer.frames.is_empty() and peer.clips.is_empty(), "no network activity before confirmation")
	session.free()
