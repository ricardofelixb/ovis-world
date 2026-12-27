extends RefCounted

const GazeVoice = preload("res://core/interaction/gaze_voice.gd")
const DeskInput = preload("res://core/terminal/desk_input.gd")
const SessionState = preload("res://core/session.gd")
const PENDING_MS := 30000

enum Confirmation { NONE, SEND, ENTER }
enum Phase { IDLE, RECORDING, PENDING }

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
	var cancel := false
	var trigger := false
	var pointing := Confirmation.NONE

var recipient := ""
var status := ""
var mic_active: bool:
	get: return _phase == Phase.RECORDING and _gaze.mic.recording
var confirmation: Confirmation:
	get: return Confirmation.SEND if _phase == Phase.PENDING and _gaze.local_take() else Confirmation.NONE
var can_send: bool:
	get: return confirmation != Confirmation.NONE
var can_cancel: bool:
	get: return _phase != Phase.IDLE

var _session: SessionState
var _gaze: GazeVoice
var _desk: DeskInput
var _phase := Phase.IDLE
var _target := ""
var _input := ""
var _expires := 0
var _neutral := false
var _talk := false
var _trigger := false


func _init(session: SessionState, gaze: GazeVoice, desk: DeskInput) -> void:
	_session = session
	_gaze = gaze
	_desk = desk
	session.input_focus_changed.connect(_focus_changed)


func _focus_changed(active: bool) -> void:
	if not active:
		cancel()


func input_device() -> String:
	return AudioServer.input_device


func now_ms() -> int:
	return Time.get_ticks_msec()


func _mic_error(frame: Frame) -> String:
	if not frame.mic_permitted:
		return "Headset microphone permission required."
	var device := input_device()
	if device.to_lower() not in ["wivrn", "wivrn microphone", "wivrn-microphone"] or (_input and device != _input):
		return "Select the WiVRn headset microphone."
	return ""


func cancel(message := "Cancelled.") -> void:
	_neutral = false
	if not can_cancel:
		return
	if _gaze.local_take():
		_gaze.stop()
	_phase = Phase.IDLE
	_input = ""
	recipient = ""
	status = message


func update(frame: Frame) -> void:
	if not frame.focused or not frame.tracked or not _session.has_input_focus or frame.cancel:
		cancel()
		return
	if not _neutral:
		_neutral = not frame.talk and not frame.trigger
		_talk = false
		_trigger = false
		return
	var pressed := frame.talk and not _talk
	var confirm := frame.trigger and not _trigger and not frame.talk
	_talk = frame.talk
	_trigger = frame.trigger
	if not can_cancel and not pressed:
		return
	if not frame.indicator_visible or frame.seated or _session.focused_agent_key:
		cancel()
		status = "Recording unavailable. Check the headset indicator and focus."
		return
	var error := _mic_error(frame)
	if error:
		cancel()
		status = error
		return
	if _phase == Phase.IDLE:
		if _desk.mic.recording:
			return
		status = _gaze.begin_local(frame.target)
		if status:
			return
		_phase = Phase.RECORDING
		_target = frame.target
		_input = input_device()
		recipient = _gaze.recipient()
	if frame.target != _target:
		cancel(GazeVoice.UNAVAILABLE)
	elif not _gaze.validate_local() or not mic_active and _phase == Phase.RECORDING:
		cancel(_gaze.voice_status() if not _gaze.local_take() else "Recording interrupted.")
	elif _phase == Phase.RECORDING and not frame.talk:
		if not _gaze.finish_local():
			cancel(_gaze.voice_status())
			return
		_phase = Phase.PENDING
		_expires = now_ms() + PENDING_MS
	elif _phase == Phase.PENDING and now_ms() >= _expires:
		cancel("Recording expired. Not sent.")
	elif _phase == Phase.PENDING and confirm and frame.pointing == Confirmation.SEND:
		_phase = Phase.IDLE
		_input = ""
		_gaze.send_local()
		status = _gaze.voice_status()
	if can_cancel:
		status = _gaze.voice_status()
