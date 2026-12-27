extends RefCounted

const GazeVoice = preload("res://core/interaction/gaze_voice.gd")
const DeskInput = preload("res://core/terminal/desk_input.gd")
const SessionState = preload("res://core/session.gd")
const PipeWireCapture = preload("pipewire_capture.gd")
const PENDING_MS := 30000
const CAPTURE_ERROR := "WiVRn capture failed. Check headset and PipeWire."
const MIC_ROUTE_HINT := "Select the WiVRn headset microphone."
const OUTPUT_HINT := "Select WiVRn as the headset audio output."

enum Confirmation { NONE, SEND, ENTER }
enum Phase { IDLE, RECORDING, PENDING, INSERTING, INSERTED, REPLY }

# Supply levels every frame, including while unfocused. The target is the
# selected agent key, not the control under the ray on the confirmation panel.
class Frame:
	var target := ""
	var seated := false
	var focused := false
	var tracked := false
	var indicator_visible := false
	var mic_permitted := false
	var talk := false
	var replay := false
	var cancel := false
	var trigger := false
	var pointing := Confirmation.NONE

var recipient := ""
var status := ""
var mic_active: bool:
	get: return _phase == Phase.RECORDING and (_desk.mic.recording if _seated else _gaze.mic.recording)
var confirmation: Confirmation:
	get:
		if _phase == Phase.PENDING and _gaze.local_take():
			return Confirmation.SEND
		if _phase == Phase.INSERTED and _desk.dictation == DeskInput.Dictation.INSERTED:
			return Confirmation.ENTER
		return Confirmation.NONE
var can_send: bool:
	get: return confirmation != Confirmation.NONE
var can_cancel: bool:
	get: return _phase != Phase.IDLE

var _pipewire: PipeWireCapture
var _session: SessionState
var _gaze: GazeVoice
var _desk: DeskInput
var _phase := Phase.IDLE
var _seated := false
var _desk_identity: Array = []
var _target := ""
var _input := ""
var _expires := 0
var _neutral := false
var _talk := false
var _trigger := false
var _replay := false


func _init(session: SessionState, gaze: GazeVoice, desk: DeskInput) -> void:
	_session = session
	_gaze = gaze
	_desk = desk
	session.input_focus_changed.connect(_focus_changed)
	session.focus_changed.connect(_seat_changed)


# Live Linux XR only. Selecting a backend does not grant mic permission.
func use_pipewire(launch: Callable = OS.execute_with_pipe) -> void:
	if OS.get_name() == "Linux" and not _pipewire and not can_cancel:
		_pipewire = PipeWireCapture.new(launch)
		_session.tree_exiting.connect(_pipewire.shutdown)


func _focus_changed(active: bool) -> void:
	if not active:
		cancel()


func _seat_changed(_key: String) -> void:
	cancel()


func audio_driver() -> String:
	return AudioServer.get_driver_name()


func input_device() -> String:
	var device := AudioServer.input_device
	# Check for stale selections before opening the stream, not every frame.
	if _input.is_empty() and device not in AudioServer.get_input_device_list():
		return ""
	return device


func output_device() -> String:
	var device := AudioServer.output_device
	if _phase == Phase.IDLE and device not in AudioServer.get_output_device_list():
		return ""
	return device


func now_ms() -> int:
	return Time.get_ticks_msec()


func _headset_output() -> bool:
	return output_device() in ["wivrn.sink", "WiVRn"]


func _mic_error(frame: Frame) -> String:
	if not frame.indicator_visible:
		return "Recording unavailable. Check the headset indicator."
	if not frame.mic_permitted:
		return "Headset microphone permission required."
	# Godot 4.8 passes the output name to pa_stream_connect_record, even
	# when input_device reports WiVRn. Never open that stream to probe it.
	if not _pipewire and audio_driver() == "PulseAudio":
		return "Recording disabled. PulseAudio cannot verify the headset microphone."
	if _pipewire and not _headset_output():
		return OUTPUT_HINT
	var device := input_device()
	# WiVRn publishes a PipeWire node name and a human-readable description.
	if device not in ["wivrn.source", "WiVRn(microphone)"] or (_input and device != _input):
		return MIC_ROUTE_HINT
	_input = device
	return ""


func cancel(message := "") -> void:
	_neutral = false
	if _pipewire:
		_pipewire.cancel()
	if can_cancel:
		if _seated:
			_desk.cancel_dictation()
		elif _gaze.local_take() or (_phase == Phase.REPLY and _gaze.reply_active()):
			_gaze.stop()
		match _phase:
			Phase.REPLY: status = "Stopped. A sent message may still complete."
			Phase.INSERTED: status = "Draft left in terminal."
			_: status = "Cancelled."
	if message:
		status = message
	_phase = Phase.IDLE
	_input = ""
	recipient = ""


func _ready_for_input(frame: Frame) -> bool:
	if not frame.focused or not frame.tracked or not _session.has_input_focus or frame.cancel:
		cancel()
		return false
	if frame.seated != _seated:
		cancel()
		_seated = frame.seated
	if not _neutral:
		_neutral = not frame.talk and not frame.trigger and not frame.replay
		_talk = false
		_trigger = false
		_replay = false
		return false
	return true


func update(frame: Frame) -> void:
	if not _ready_for_input(frame):
		return
	# Sample edges before consuming receipts or finishing a take. A trigger
	# already down when the choice appears cannot confirm that choice.
	var pressed := frame.talk and not _talk
	var confirm := frame.trigger and not _trigger and not frame.talk and frame.pointing == confirmation and can_send
	_talk = frame.talk
	_trigger = frame.trigger
	var replay := frame.replay and not _replay and not _seated
	_replay = frame.replay
	if not can_cancel and not pressed and not replay:
		return
	if not _seated and _gaze.can_speak() and not _headset_output():
		cancel(OUTPUT_HINT)
	elif _phase == Phase.REPLY:
		if replay:
			cancel()
		else:
			_update_reply()
	elif replay and not can_cancel and not pressed:
		var refusal := _gaze.replay(frame.target)
		if refusal:
			cancel(refusal)
		else:
			_phase = Phase.REPLY
			_update_reply()
	else:
		_update_take(frame, confirm)


func _update_take(frame: Frame, confirm: bool) -> void:
	var error := _mic_error(frame)
	if error:
		cancel(error)
	elif _phase == Phase.IDLE:
		_begin(frame.target)
	elif frame.target != _target:
		cancel(GazeVoice.UNAVAILABLE)
	elif _phase != Phase.RECORDING and now_ms() >= _expires:
		match _phase:
			Phase.INSERTING: cancel("Dictation timed out. Check the terminal.")
			Phase.INSERTED: cancel("Confirmation expired. Draft left in terminal.")
			Phase.PENDING: cancel("Recording expired. Not sent.")
	else:
		var holding := _talk
		if _pipewire and _phase == Phase.RECORDING:
			var mic := _desk.mic if _seated else _gaze.mic
			match _pipewire.poll(mic, _talk):
				ERR_BUSY: holding = true
				OK: holding = false
				_:
					cancel(CAPTURE_ERROR)
					return
		if _seated:
			_update_desk(confirm, holding)
		else:
			_update_roaming(confirm, holding)


func _begin(key: String) -> void:
	if _gaze.mic.recording or _desk.mic.recording or key.is_empty():
		cancel(GazeVoice.UNAVAILABLE)
		return
	var mic := _desk.mic if _seated else _gaze.mic
	mic.external_input = _pipewire != null
	if _seated:
		_desk_identity = _gaze.desk_identity(key)
		if _desk_identity.is_empty() or not _desk.begin_dictation(key):
			mic.external_input = false
			cancel("Dictation unavailable. Check the terminal and drive permission.")
			return
		recipient = _desk_identity[2]
		status = "Listening…"
	else:
		var refusal := _gaze.begin_local(key)
		if refusal:
			mic.external_input = false
			cancel(refusal)
			return
		recipient = _gaze.recipient()
		status = _gaze.voice_status()
	_phase = Phase.RECORDING
	_target = key
	# Godot can fall back to Default when opening a disconnected device.
	if input_device() != _input:
		cancel(MIC_ROUTE_HINT)
	elif _pipewire and not _headset_output():
		cancel(OUTPUT_HINT)
	elif _pipewire and (not mic_active or not mic.external_input or not _pipewire.start()):
		cancel(CAPTURE_ERROR)


func _update_roaming(confirm: bool, holding: bool) -> void:
	if _phase == Phase.RECORDING and not holding:
		if not _gaze.finish_local():
			cancel(_gaze.voice_status())
			return
		_phase = Phase.PENDING
		_expires = now_ms() + PENDING_MS
	elif confirm:
		if not _gaze.send_local():
			cancel(_gaze.voice_status())
			return
		_phase = Phase.REPLY
		_input = ""
		_update_reply()
		return
	elif not _gaze.validate_local() or (_phase == Phase.RECORDING and not mic_active):
		cancel(_gaze.voice_status())
		return
	status = _gaze.voice_status()


func _update_reply() -> void:
	_gaze.update(true, 0.0)
	status = _gaze.voice_status()
	if _gaze.reply_active():
		recipient = _gaze.recipient()
	else:
		_phase = Phase.IDLE
		recipient = ""


func _update_desk(confirm: bool, holding: bool) -> void:
	if not _desk.can_dictate(_target) or _desk_identity != _gaze.desk_identity(_target):
		cancel(GazeVoice.UNAVAILABLE)
		return
	if _phase == Phase.RECORDING:
		if not mic_active:
			cancel("Recording interrupted.")
			return
		if holding:
			var left := _desk.mic.countdown_seconds()
			status = "Listening · %ds left" % left if left else "Listening…"
			return
		_desk.insert_dictation()
		_phase = Phase.INSERTING
		_expires = now_ms() + PENDING_MS
	match _desk.dictation:
		DeskInput.Dictation.INSERTING:
			status = "Transcribing…"
		DeskInput.Dictation.INSERTED:
			if _phase == Phase.INSERTING:
				_phase = Phase.INSERTED
				_expires = now_ms() + PENDING_MS
				status = "Inserted. Enter submits the current line. Cancel leaves the draft."
			elif confirm:
				cancel("Enter sent." if _desk.submit_dictation(_target) else GazeVoice.UNAVAILABLE)
		_:
			cancel(_desk.notice.text if _desk.notice.visible else "Dictation cancelled.")
