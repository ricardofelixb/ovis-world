extends Node3D

const SessionState = preload("res://core/session.gd")
const Binder = preload("res://core/presentation/desk_binder.gd")
const DeskInput = preload("res://core/terminal/desk_input.gd")
const Pointer = preload("res://core/interaction/pointer.gd")
const StationPointer = preload("station_pointer.gd")
const Target = Pointer.Interactable
const REACH := 8.0 # DeskBinder's watch radius, also enforced at the ray origin.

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


var focused_key: String:
	get: return _key

var _session: SessionState
var _binder: Binder
var _eye: Camera3D
var _previous_eye: Camera3D
var _pointer: Pointer
var _input: DeskInput
var _source := ""
var _neutral := false
var _intent: Target
var _origin: Vector3
var _ray: Vector3
var _watch: Target
var _key := ""
var _identity: Array = []
var _screen: MeshInstance3D


func setup(session: SessionState, binder: Binder, eye: Camera3D, pointer: Pointer, input: DeskInput = null) -> void:
	_session = session
	_binder = binder
	_eye = eye
	_previous_eye = binder.range_eye
	binder.range_eye = eye
	_pointer = pointer
	_input = input
	session.input_focus_changed.connect(_input_focus_changed)
	session.focus_changed.connect(_focus_changed)


func _ready_to_read() -> bool:
	return is_instance_valid(_session) and _session.has_input_focus and _session.has_live_snapshot() \
		and is_instance_valid(_binder) and _binder.is_inside_tree() and is_instance_valid(_eye) \
		and _eye.is_inside_tree() and _binder.range_eye == _eye and _eye.global_position.is_finite()


func _monitor(target: Target) -> MeshInstance3D:
	if not target or target.key.is_empty() or target.cycle_team.is_valid() or not is_instance_valid(target.desk):
		return null
	var key := target.key
	var stamp := _binder.identity(key)
	if stamp.is_empty() or stamp != target.identity or _binder.desk_for_agent(key) != target.desk:
		return null
	var place := _binder.seating.location(key)
	var station := _binder.stations[place.y - 1]
	var lead := _binder.seating.lead_for(key)
	if station.trip or station.key != lead or station.desk != target.desk:
		return null
	if key != lead and (not station.team or not station.team.targets().has(key)):
		return null
	while true:
		var row: Dictionary = _session.mirror.agents[key]
		var machine: Dictionary = _session.mirror.machines.get(row.get("machineId"), {})
		if row.get("freshness") != "live" or machine.get("freshness") != "live" or not row.get("terminalId"):
			return null
		if key == lead:
			break
		key = row.parentKey
	var screen := station.desk.get_node_or_null(^"monitor_surface") as MeshInstance3D
	return screen if screen and screen.is_visible_in_tree() else null


# Resolve occlusion before range. A closer object with a short action radius
# must still block a farther desk. Pointer retains its own miniature priority.
func _nearest(origin: Vector3, ray: Vector3) -> Target:
	var target := _pointer.hit(origin, ray, true)
	if not target or not is_instance_valid(target.desk) or not target.desk.is_inside_tree() \
		or origin.distance_to(target.desk.global_position) > REACH:
		return null
	var point: Vector3 = target.contact(origin, ray)
	return target if origin.distance_to(point) <= target.max_distance else null


func _visible_from_eye(target: Target) -> bool:
	var eye := _eye.global_position
	return _nearest(eye, eye.direction_to(target.bounds.get_center())) == target


func _pick() -> Target:
	var target := _nearest(_origin, _ray)
	return target if _monitor(target) and _visible_from_eye(target) else null


# Sample both sources together once per frame. A held action never transfers.
func aim(controller: Aim, hand: Aim = null) -> String:
	_intent = null
	var use_controller := controller and controller.valid()
	var sample := controller if use_controller else hand
	if not sample or not sample.valid() or not _ready_to_read():
		release()
		return ""
	var source := ("controller:" if use_controller else "hand:") + str(sample.device)
	var edge := source == _source and _neutral and sample.pressed
	_source = source
	_neutral = not sample.pressed
	_origin = sample.origin
	_ray = sample.direction.normalized()
	var target := _pick()
	if not target:
		return ""
	if edge:
		_intent = target
	return target.key


func focus_intent() -> bool:
	var target := _intent
	_intent = null
	if not target or not _ready_to_read() or not _session.focused_agent_key.is_empty() or _pick() != target:
		return false
	var key := target.key
	var stamp := target.identity.duplicate(true)
	var screen := _monitor(target)
	_session.focus(key)
	if _session.focused_agent_key != key:
		return false
	_key = key
	_identity = stamp
	_watch = target
	_screen = screen
	return validate()


func _process(_delta: float) -> void:
	validate()


func validate() -> bool:
	if not _watch:
		return false
	if not _ready_to_read() or _session.focused_agent_key != _key or _session.desk_agent_key != _key \
		or _watch.key != _key or _watch.identity != _identity or not is_instance_valid(_screen) \
		or _monitor(_watch) != _screen or not _visible_from_eye(_watch):
		release()
		return false
	return true


# Only call on a separate, explicit dictation gesture. DeskInput owns both
# asynchronous grant verification and cancellation on Session focus changes.
func request_grant() -> void:
	if validate() and is_instance_valid(_input) and not _input.screen.visible and not _input.seated_panel.is_active():
		_input.begin()


func _input_focus_changed(active: bool) -> void:
	if not active:
		release()


func _focus_changed(_agent_key: String) -> void:
	_watch = null
	_key = ""
	_identity = []
	_screen = null
	_intent = null
	_source = ""


func release() -> void:
	var owned := _watch and is_instance_valid(_session) and _session.focused_agent_key == _key
	_focus_changed("")
	if owned:
		_session.depart()


func _exit_tree() -> void:
	release()
	if is_instance_valid(_binder) and _binder.range_eye == _eye:
		_binder.range_eye = _previous_eye if is_instance_valid(_previous_eye) else null
