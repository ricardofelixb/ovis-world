extends "res://tests/case.gd"

const Actions = preload("res://xr/speech/voice_actions.gd")
const Voice = preload("res://core/interaction/gaze_voice.gd")
const Desk = preload("res://core/terminal/desk_input.gd")
const Peer = preload("res://tests/cards/test_desk.gd").Peer
const Room = preload("res://worlds/meridian/meridian.tscn")

class AudioPeer extends Peer:
	var bytes := 0

	func clip(id: int, wav: PackedByteArray) -> void:
		bytes = wav.size()
		super(id, wav)

class Simulated extends Actions:
	var input := "WiVRn microphone"
	var now := 0

	func input_device() -> String:
		return input

	func now_ms() -> int:
		return now

var session := Voice.SessionState.new()
var peer := AudioPeer.new()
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


func _send() -> void:
	frame.pointing = Actions.Confirmation.SEND
	frame.trigger = true
	actions.update(frame)


func test_only_a_fresh_send_transfers_the_named_clip_once() -> void:
	_mount()
	_hold()
	_send()
	_release()
	_send()
	check(peer.frames.is_empty() and peer.clips.is_empty(), "held trigger does not confirm on release")
	frame.trigger = false
	actions.update(frame)
	frame.pointing = Actions.Confirmation.NONE
	frame.trigger = true
	actions.update(frame)
	_send()
	check(peer.clips.is_empty(), "dragging onto Send is not a press")
	frame.trigger = false
	actions.update(frame)
	_send()
	_send()
	frame.trigger = false
	actions.update(frame)
	_send()
	check(peer.frames.size() == 1 and str(peer.frames[0].type) == "talk.begin" and str(peer.frames[0].agent_key) == "a"
		and str(peer.frames[0].stamp) == "one" and peer.clips == [peer.frames[0].clip_id] and peer.bytes == 8044, "one named take followed by one WAV")
	check(not actions.can_send and not gaze.local_take(), "confirmation consumed")
	session.free()


func test_interruption_discards_capture_and_prevents_confirmation() -> void:
	_mount()
	for cause: String in ["focused", "tracked", "indicator_visible", "mic_permitted", "cancel", "glyph", "application", "route", "target", "stamp", "drive", "actor", "setup", "lounge"]:
		_hold()
		check(gaze.mic.recording, "began before " + cause)
		var station := binder.stations[binder.seating.location("a").y - 1]
		var actor := station.cues.actor
		if cause in ["target", "stamp", "drive", "actor", "setup", "lounge"]:
			_release()
		match cause:
			"cancel": frame.cancel = true
			"glyph": gaze.hide()
			"application": session.notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
			"route": actions.input = "Default"
			"target": frame.target = "b"
			"stamp": session.mirror.agents.a.previewStamp = "two"
			"drive": session.mirror.machines.m.drive = false
			"actor": station.cues.actor = null
			"setup": peer.voices.state = "absent"
			"lounge":
				session.reduced_motion = true
				binder.prepare_lounge()
				check(binder.move_lead("a", Voice.Binder.Seating.DESKS + 1, RID()), "move to the laptop")
			_: frame.set(cause, false)
		_send()
		check(not actions.can_send and not gaze.local_take() and not gaze.mic.recording and gaze.mic.samples == 0, "discard on " + cause)
		if cause == "actor":
			station.cues.actor = actor
		session.mirror.agents.a.previewStamp = "one"
		session.mirror.machines.m.drive = true
		peer.voices.state = "ready"
		session.notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
		gaze.show()
		frame.target = "a"
		frame.cancel = false
		frame.mic_permitted = true
		frame.indicator_visible = true
		frame.focused = true
		frame.tracked = true
		actions.input = "WiVRn microphone"
		frame.talk = true
		actions.update(frame)
		check(not gaze.mic.recording, "returning with A held does not start recording")
		frame.trigger = false
		_release()
	for sent: Dictionary in peer.frames:
		check(str(sent.type) == "prs.watch", "only workspace watches may change on blur and seat moves")
	check(peer.clips.is_empty(), "no remote take, even on a simultaneous Send")
	session.free()


func test_denied_or_unknown_microphone_never_records() -> void:
	_mount()
	frame.mic_permitted = false
	_hold()
	check(not actions.mic_active and "permission" in actions.status, "permission required before capture")
	frame.mic_permitted = true
	_release()
	for device: String in ["Default", "Webcam", "Monitor of WiVRn", ""]:
		actions.input = device
		_hold()
		check(not gaze.mic.recording and "WiVRn" in actions.status, "refuse ambiguous input: " + device)
		_release()
	check(peer.frames.is_empty() and peer.clips.is_empty(), "permission failure stays local")
	session.free()
