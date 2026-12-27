extends Node3D

const SessionState = preload("res://core/session.gd")
const Binder = preload("res://core/presentation/desk_binder.gd")
const DeskInput = preload("res://core/terminal/desk_input.gd")
const Pointer = preload("res://core/interaction/pointer.gd")
const StationPointer = preload("station_pointer.gd")
const Target = Pointer.Interactable
const REACH := 8.0 # DeskBinder's watch radius, also enforced at the ray origin.
const PANEL_SIZE := Vector2(1.28, 0.72)
const MISS := Vector2(-1, -1)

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

var panel := MeshInstance3D.new()
var beam := MeshInstance3D.new()
var panel_uv := MISS
var _beam_material := StandardMaterial3D.new()
var _enlarged := false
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
	session.terminal_view.painted.connect(_sync_panel)
	var quad := QuadMesh.new()
	quad.size = PANEL_SIZE
	panel.mesh = quad
	var line := BoxMesh.new()
	line.size = Vector3(0.003, 0.003, 1)
	beam.mesh = line
	_beam_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	beam.material_override = _beam_material
	for part: MeshInstance3D in [panel, beam]:
		part.hide()
		part.top_level = true
		part.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(part)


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
		if machine.get("state") != "connected" or machine.get("freshness") != "live" \
			or row.get("freshness") != "live" or not row.get("terminalId"):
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


func _trace(distance: float, hit: bool) -> void:
	if distance < 0.001:
		beam.hide()
		return
	_beam_material.albedo_color = Color("65efd5") if hit else Color("8294a6")
	var up := Vector3.RIGHT if absf(_ray.y) > 0.99 else Vector3.UP
	var basis := Basis.looking_at(_ray, up)
	basis.z *= distance
	beam.global_transform = Transform3D(basis, _origin + _ray * distance * 0.5)
	beam.show()


# The ray stops on the front face in local panel coordinates, never at a
# projected desktop pixel. No input events are pushed to the SubViewport.
func _panel_hit() -> bool:
	if not panel.visible:
		return false
	var local := panel.to_local(_origin)
	var direction := panel.global_basis.inverse() * _ray
	if local.z <= 0 or direction.z >= -0.0001:
		return false
	var distance := -local.z / direction.z
	var point := local + direction * distance
	var uv := Vector2(point.x, -point.y) / PANEL_SIZE + Vector2(0.5, 0.5)
	if distance > REACH or not Rect2(0, 0, 1, 1).has_point(uv):
		return false
	var other := _pointer.hit(_origin, _ray, true)
	# The desk's selection volume can surround its own enlarged display.
	if other == _watch:
		other = null
	if not _pointer.unobstructed(_origin, _ray, _origin + _ray * distance, other):
		return false
	panel_uv = uv
	_trace(distance, true)
	return true


# Sample both sources together once per frame. A held action never transfers.
func aim(controller: Aim, hand: Aim = null) -> String:
	_intent = null
	panel_uv = MISS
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
	if _watch:
		if validate() and not _panel_hit():
			beam.hide()
		return ""
	var target := _pick()
	if not target:
		_trace(0.35, false)
		return ""
	var point: Vector3 = target.contact(_origin, _ray)
	_trace(_origin.distance_to(point), true)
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
	if validate() and panel.visible and _screen.material_override != panel.material_override:
		# Clearing an empty status restores the idle material without a paint.
		_sync_panel()


func validate() -> bool:
	if not _watch:
		return false
	if not _ready_to_read() or _session.focused_agent_key != _key or _session.desk_agent_key != _key \
		or _watch.key != _key or _watch.identity != _identity or not is_instance_valid(_screen) \
		or _monitor(_watch) != _screen or not _visible_from_eye(_watch):
		release()
		return false
	return true


# Capture a reading pose once, not once per frame. Reopening places it anew.
func enlarge(enabled: bool) -> void:
	if not validate() or enabled == _enlarged:
		return
	_enlarged = enabled
	if enabled:
		var forward := -_eye.global_basis.z.normalized()
		var up := _eye.global_basis.y if absf(forward.y) > 0.99 else Vector3.UP
		# Keep the lid behind the text without turning off stereo depth tests.
		var depth := (_screen.global_position - _eye.global_position).dot(forward)
		var distance := clampf(depth - 0.20, 0.65, 1.05)
		var basis := Basis.looking_at(forward, up).scaled(Vector3.ONE * (distance / 1.05))
		panel.global_transform = Transform3D(basis, _eye.global_position + forward * distance)
	_sync_panel()


func _sync_panel() -> void:
	var view := _session.terminal_view
	panel.visible = _enlarged and is_instance_valid(_screen) and (view.grid_size != Vector2i.ZERO or not view.notice_text().is_empty())
	panel.material_override = _screen.material_override if panel.visible else null
	if not panel.visible:
		panel_uv = MISS


func zoom(steps: int) -> void:
	if validate():
		_session.terminal_view.frame_monitor(steps)
		_sync_panel()


# Positive cells move the window right/down. Follow resumes cursor tracking.
func scroll(cells: Vector2i) -> void:
	if validate() and cells != Vector2i.ZERO and _session.terminal_view.grid_size != Vector2i.ZERO:
		var crop := _session.terminal_view.monitor
		crop.following = false
		crop.window.position += cells
		_session.terminal_view.frame_monitor()
		_sync_panel()


func follow() -> void:
	if validate():
		_session.terminal_view.monitor.following = true
		_session.terminal_view.frame_monitor()
		_sync_panel()


# Only call on a separate, explicit dictation gesture. DeskInput owns both
# asynchronous grant verification and cancellation on Session focus changes.
func request_grant() -> void:
	if validate() and is_instance_valid(_input) and not _input.screen.visible and not _input.seated_panel.is_active():
		_input.begin()


func _input_focus_changed(active: bool) -> void:
	if not active:
		release()


func _focus_changed(_agent_key: String) -> void:
	_enlarged = false
	panel_uv = MISS
	panel.hide()
	panel.material_override = null
	beam.hide()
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
