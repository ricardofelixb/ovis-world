extends RefCounted

const Pointer = preload("res://core/interaction/pointer.gd")
const Target = preload("res://core/interaction/interactable.gd")
const Walk = preload("res://core/interaction/walk.gd")

# The interaction boxes deliberately omit parts of the tabletop. Protect the
# entire work area, including the far stool, from every viewing angle.
const WORK_AREA := AABB(Vector3(-1.12, 0.6, -1.0), Vector3(2.24, 1.1, 1.5))
const CLOSE_AMOUNT := 0.065
const READING_AMOUNT := 0.032
const MIN_AMOUNT := 0.001
const DWELL := 0.15
const EASE_SECONDS := 0.45
const RACK_SECONDS := 0.24

var _eye: Camera3D
var _room: CameraAttributesPractical
var _lens: CameraAttributesPractical
var _focused: Target
var _candidate: Target
var _dwell := 0.0
var _rack_from := 0.0
var _rack_time := 0.0
var _from := 0.0
var _elapsed := 0.0
var _duration := EASE_SECONDS
var _seated := false
var _fading := false
var _paused := false
var _view: Transform3D


func setup(eye: Camera3D, room: WorldEnvironment) -> void:
	_eye = eye
	_room = room.camera_attributes as CameraAttributesPractical
	_lens = _room.duplicate() as CameraAttributesPractical
	_lens.dof_blur_far_enabled = true
	_lens.dof_blur_far_transition = 5.0
	_lens.dof_blur_amount = 0.0


func clear() -> void:
	if _eye and _eye.attributes == _lens:
		_eye.attributes = null
	if _focused:
		_lens.dof_blur_amount = 0.0
	_fading = false
	_paused = false
	_focused = null
	_seated = false
	_candidate = null
	_dwell = 0.0


func revalidate(pointer: Pointer) -> void:
	if _focused and not pointer.targets.has(_focused):
		clear()
	if _candidate and not pointer.targets.has(_candidate):
		_candidate = null


# Only an acquired desk gets the larger silhouette. Never change the action ray.
func across_desk(pointer: Pointer, ray: Vector3, hit: Target) -> Target:
	if not _focused or (hit and hit.desk == _focused.desk):
		return hit
	var desk := _focused.desk
	var local := desk.global_transform.affine_inverse()
	var point: Variant = WORK_AREA.intersects_ray(local * _eye.global_position, local.basis * ray)
	if point == null:
		return hit
	var contact: Vector3 = point
	return _focused if pointer.unobstructed(_eye.global_position, ray, desk.to_global(contact), hit) else hit


func sync_camera() -> bool:
	if not _eye or not _eye.current or (_eye.attributes and _eye.attributes != _lens):
		return false
	if _paused and not _view.is_equal_approx(_eye.global_transform):
		clear()
	# Camera overrides replace exposure too, even during dwell and travel.
	_lens.exposure_multiplier = _room.exposure_multiplier
	return true


func pause(delta: float) -> void:
	_candidate = null
	if not _focused or (_paused and _eye.attributes != _lens):
		return
	var opening := not _paused
	if opening:
		_paused = true
		_view = _eye.global_transform
	_blend(delta, 0.0, opening, 0.12)


func _back_edge(desk: Node3D) -> float:
	var local := _eye.global_transform.affine_inverse() * desk.global_transform
	return -(local * WORK_AREA).position.z + 0.15


func retreat(delta: float) -> void:
	# The eye is still pulling back during the fade, especially on seat exit.
	if _focused:
		_follow_depth(delta, true)
	advance(delta, null, false)


func advance(delta: float, target: Target, seated: bool) -> void:
	var desk := target.desk if target else null
	if _paused and desk != _focused.desk:
		clear()
	var resuming := _paused
	_paused = false
	var goal := 0.0
	if desk:
		var distance := _eye.global_position.distance_to(desk.to_global(Vector3(0, 1.1, 0)))
		goal = (READING_AMOUNT if seated else CLOSE_AMOUNT) * (1.0 - smoothstep(1.65, 4.0, distance))
	if goal < MIN_AMOUNT:
		if _focused:
			_blend(delta, 0.0, _candidate != null)
		_candidate = null
		return

	# Helpers share a desk. Only that same desk can reclaim a fading lens
	# without dwelling. Count just the part of the frame left after dwell.
	var same := _focused != null and desk == _focused.desk
	if not same and not seated:
		if not _candidate or desk != _candidate.desk:
			_dwell = 0.0
		_candidate = target
		_dwell += delta
		if _dwell < DWELL:
			return
		delta = _dwell - DWELL
	_candidate = null
	if not same:
		_rack_from = _lens.dof_blur_far_distance
		_rack_time = 0.0 if _focused else RACK_SECONDS
	_focused = target
	_follow_depth(delta)
	var changing_seat := seated != _seated
	_seated = seated
	var duration := Walk.SIT_SECONDS if changing_seat else EASE_SECONDS
	_blend(delta, goal, not same or changing_seat, 0.18 if resuming else duration)


# Rack between desks without clearing the lens. Once acquired, follow
# the back edge immediately on retreat and ease only inward.
func _follow_depth(delta: float, retreating := false) -> void:
	var depth := _back_edge(_focused.desk)
	if _rack_time < RACK_SECONDS:
		_rack_time += delta
		depth = lerpf(_rack_from, depth, smoothstep(0, RACK_SECONDS, _rack_time))
	elif retreating:
		depth = maxf(depth, _lens.dof_blur_far_distance)
	elif _lens.dof_blur_amount > 0:
		depth = maxf(depth, lerpf(_lens.dof_blur_far_distance, depth, 1.0 - exp(-8 * delta)))
	_lens.dof_blur_far_distance = depth


func _blend(delta: float, goal: float, restart := false, duration := EASE_SECONDS) -> void:
	if restart or _fading != (goal == 0.0):
		_from = _lens.dof_blur_amount
		_elapsed = 0.0
		_duration = duration
		_fading = goal == 0.0
	_elapsed += delta
	var amount := lerpf(_from, goal, smoothstep(0, _duration, _elapsed))
	if _fading and amount < MIN_AMOUNT:
		if _paused:
			_lens.dof_blur_amount = 0.0
			_eye.attributes = null
		else:
			clear()
		return
	_lens.dof_blur_amount = amount
	if _eye.attributes != _lens:
		_eye.attributes = _lens
