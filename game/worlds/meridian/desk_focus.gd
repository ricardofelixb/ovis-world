extends RefCounted

const Pointer = preload("res://core/interaction/pointer.gd")
const Target = preload("res://core/interaction/interactable.gd")

# The interaction boxes deliberately omit parts of the tabletop. Protect the
# entire work area, including the far stool, from every viewing angle.
const WORK_AREA := AABB(Vector3(-1.12, 0.6, -1.0), Vector3(2.24, 1.1, 1.5))
const CLOSE_AMOUNT := 0.065
const READING_AMOUNT := 0.032
const MIN_AMOUNT := 0.001

var _eye: Camera3D
var _room: CameraAttributesPractical
var _lens: CameraAttributesPractical
var _focused: Target
var _desk: Node3D
var _dwell := 0.0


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
		_lens.dof_blur_amount = 0.0
	_focused = null
	_desk = null
	_dwell = 0.0


func revalidate(pointer: Pointer) -> void:
	if _focused and not pointer.targets.has(_focused):
		clear()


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


func advance(delta: float, target: Target, seated: bool) -> void:
	if not _eye or not _eye.current or (_eye.attributes and _eye.attributes != _lens):
		clear()
		return
	# Dwell on the desk, not its individual helpers. A momentary miss should
	# fade the existing focus, not start a fresh wait on re-entry.
	var desk := target.desk if target else null
	if desk != _desk:
		_dwell = 0.0
		_desk = desk
	_dwell += delta
	var goal := 0.0
	if desk and (seated or _lens.dof_blur_amount > 0 or _dwell >= 0.15):
		goal = _focus_desk(delta, seated)
		if goal > 0:
			_focused = target
	var amount := lerpf(_lens.dof_blur_amount, goal, 1.0 - exp(-7 * delta))
	# The first step toward visible blur can be tiny at high refresh rates.
	if goal == 0.0 and amount < MIN_AMOUNT:
		if _eye.attributes == _lens:
			clear()
		return
	_lens.dof_blur_amount = amount
	# Camera overrides replace exposure too. Follow the live atmosphere
	# without changing the lens seen by reflections, shots or the overview.
	_lens.exposure_multiplier = _room.exposure_multiplier
	if _eye.attributes != _lens:
		_eye.attributes = _lens


func _focus_desk(delta: float, seated: bool) -> float:
	var local := _eye.global_transform.affine_inverse() * _desk.global_transform
	var distance := (local * Vector3(0, 1.1, 0)).length()
	var goal := (READING_AMOUNT if seated else CLOSE_AMOUNT) * (1.0 - smoothstep(1.65, 4.0, distance))
	# A distant desk behind the target is a miss, not a new focus plane.
	if goal < MIN_AMOUNT:
		return 0.0
	# Camera space looks down -Z. Ease inward, but never let the plane
	# lag behind the back edge when standing up or backing away.
	var depth := -(local * WORK_AREA).position.z + 0.15
	if _lens.dof_blur_amount > 0:
		depth = maxf(depth, lerpf(_lens.dof_blur_far_distance, depth, 1.0 - exp(-8 * delta)))
	_lens.dof_blur_far_distance = depth
	return goal
