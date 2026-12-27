extends Node3D

const SessionState = preload("res://core/session.gd")
const Binder = preload("res://core/presentation/desk_binder.gd")
const DeskInput = preload("res://core/terminal/desk_input.gd")
const Pointer = preload("res://core/interaction/pointer.gd")
const Target = Pointer.Interactable

# World-space aim. Pass null for an untracked pose; pressed means trigger or
# deliberate pinch, never merely a tracked hand. Use distinct IDs for left/right.
class Aim:
	var origin: Vector3
	var direction: Vector3
	var pressed: bool
	var device: StringName

	func _init(at: Vector3, ray: Vector3, down := false, id: StringName = &"") -> void:
		origin = at
		direction = ray
		pressed = down
		device = id

	func valid() -> bool:
		return origin.is_finite() and direction.is_finite() and not direction.is_zero_approx()


var _session: SessionState
var _binder: Binder
var _eye: Camera3D
var _previous_eye: Camera3D
var _pointer: Pointer
var _input: DeskInput
var _source := ""
var _neutral := false
var _intent: Target
var _key := ""


func setup(session: SessionState, binder: Binder, eye: Camera3D, pointer: Pointer, input: DeskInput = null) -> void:
	_session = session
	_binder = binder
	_eye = eye
	_previous_eye = binder.range_eye
	binder.range_eye = eye
	_pointer = pointer
	_input = input


# Sample both sources together once per frame. A held action never transfers.
func aim(controller: Aim, hand: Aim = null) -> String:
	_intent = null
	var use_controller := controller and controller.valid()
	var sample := controller if use_controller else hand
	if not sample or not sample.valid():
		_source = ""
		return ""
	var source := ("controller:" if use_controller else "hand:") + str(sample.device)
	var edge := source == _source and _neutral and sample.pressed
	_source = source
	_neutral = not sample.pressed
	var target := _pointer.hit(sample.origin, sample.direction.normalized())
	if not target or target.key.is_empty():
		return ""
	if edge:
		_intent = target
	return target.key


func focus_intent() -> bool:
	var target := _intent
	_intent = null
	if not target or not _session.focused_agent_key.is_empty():
		return false
	_session.focus(target.key)
	if _session.focused_agent_key != target.key:
		return false
	_key = target.key
	return true


func release() -> void:
	_intent = null
	_source = ""
	if not _key.is_empty() and _session.focused_agent_key == _key:
		_session.depart()
	_key = ""


func _exit_tree() -> void:
	release()
	if is_instance_valid(_binder) and _binder.range_eye == _eye:
		_binder.range_eye = _previous_eye if is_instance_valid(_previous_eye) else null
