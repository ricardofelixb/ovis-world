extends Node3D
## Call advance once per rendered frame while this component owns travel input.

const Geometry = preload("geometry.gd")
const Visuals = preload("visuals.gd")
const Walk = preload("res://core/interaction/walk.gd")
const FloorPlan = preload("res://worlds/shared/floor_plan.gd")
const Pointer = preload("res://core/interaction/pointer.gd")
const Lounge = preload("res://core/presentation/lounge.gd")

signal relocation_finished(applied: bool)

enum Preview { HIDDEN, VALID, BLOCKED }
enum SnapAngle { DEGREES_30 = 30, DEGREES_45 = 45 }
enum Relocation { IDLE, QUEUED, COVERED, COMMITTING, REVEAL }

## World-space feet point and optional look-at point. Supply the canonical arrival
## point as reference when changing floors, even when the floors share a map.
class Destination:
	var point: Vector3
	var facing_point: Vector3
	var arrival_reference: Vector3

	func _init(feet: Vector3, face := Vector3.INF, arrival := Vector3.INF) -> void:
		point = feet
		facing_point = face
		arrival_reference = arrival

class InputFrame:
	var tracking_valid := false
	var aim_valid := false
	var origin_pose := Transform3D.IDENTITY # Sample the bound origin's world transform.
	var aim_pose := Transform3D.IDENTITY # World space, with -Z forward.
	var move_stick := Vector2.ZERO # +Y forward, +X right.
	var turn_stick := Vector2.ZERO
	var back := false
	var reduced_motion := false

const ENGAGE := 0.65
const NEUTRAL := 0.2
const ARC_SPEED := 8.0
const ARC_GRAVITY := 12.0
const ARC_STEP := 0.032
const DESK_RANGE := 6.0
const RELEASE_TOLERANCE := 0.15
const MAX_WALK_DELTA := 1.0 / 30.0

var snap_degrees := SnapAngle.DEGREES_30
var smooth_walk := false
var vignette := 0.0
var relocating: bool:
	get: return _relocation != Relocation.IDLE
var cover: float:
	get: return 1.0 if _relocation >= Relocation.COVERED else 0.0
var preview := Preview.HIDDEN
var preview_point := Vector3.ZERO
var preview_arc := PackedVector3Array()

var _floor := Geometry.new()
var _visuals := Visuals.new()
var _origin: Node3D
var _eye: Node3D
var _wait_neutral := true
var _turn_held := false
var _aiming := false
var _walking := false
var _map: RID
var _binding := 0
var _anchor := Vector3.INF
var _relocation := Relocation.IDLE
var _resolve := Callable()
var _applied := false


func _init() -> void:
	add_child(_visuals)


func bind_rig(origin: Node3D, tracked_eye: Node3D) -> void:
	assert(origin.is_ancestor_of(tracked_eye))
	_origin = origin
	_eye = tracked_eye
	_anchor = Vector3.INF
	cancel_input()


func bind_floor(walk: NavigationRegion3D, plan: FloorPlan, pointer: Pointer) -> void:
	_floor.bind(walk, plan, pointer)
	_map = _floor.map()
	_binding += 1
	_anchor = Vector3.INF
	if _relocation != Relocation.COMMITTING:
		cancel_input()


## Queue one instant relocation. The resolver runs synchronously after a full
## covered frame; return null to abort. Revalidate live destination data there.
## The resolver may commit a floor change and bind its ready Walk region there.
func request_relocation(resolve: Callable) -> bool:
	if relocating or not resolve.is_valid() or not _floor.ready():
		return false
	_reset_sticks()
	_resolve = resolve
	_applied = false
	_relocation = Relocation.QUEUED
	_present()
	return true


func request_return() -> bool:
	if not _anchor.is_finite() or _map != _floor.map() or not _floor.ready() or not _floor.on_floor(_anchor):
		return false
	return request_relocation(func() -> Destination: return Destination.new(_anchor, Vector3.INF, _anchor))


func cancel_input() -> void:
	_reset_sticks()
	if relocating:
		_finish_relocation()
	_present()


func _reset_sticks() -> void:
	_wait_neutral = true
	_turn_held = false
	vignette = 0.0
	_clear_preview()


func advance(delta: float, frame: InputFrame) -> void:
	_advance(delta, frame)
	_present()


func _present() -> void:
	var head := _eye.global_position if is_instance_valid(_eye) and _eye.is_inside_tree() else Vector3.ZERO
	_visuals.present_preview(preview_arc, preview_point, preview == Preview.VALID, head)
	_visuals.present_comfort(head, cover, vignette)


func _advance(delta: float, frame: InputFrame) -> void:
	if _map != _floor.map():
		_map = _floor.map()
		_anchor = Vector3.INF
		cancel_input()
		return
	if not _usable(frame) or frame.back:
		cancel_input()
		return
	if relocating:
		_advance_relocation(frame.origin_pose)
		return
	_remember_anchor()
	var walking := smooth_walk and not frame.reduced_motion
	if walking != _walking:
		_walking = walking
		_reset_sticks()
	if _wait_neutral:
		if frame.move_stick.length() <= NEUTRAL and frame.turn_stick.length() <= NEUTRAL:
			_wait_neutral = false
		return
	vignette = 0.0
	if frame.turn_stick.length() <= NEUTRAL:
		_turn_held = false
	if not _turn_held and absf(frame.turn_stick.x) >= ENGAGE:
		_turn_held = true
		if not _aiming:
			_origin.global_transform = _pivot(frame.origin_pose, -signf(frame.turn_stick.x) * deg_to_rad(snap_degrees))
			return
	if _walking:
		_step_walk(delta, frame)
		return
	if not _aiming and frame.move_stick.y < ENGAGE:
		return
	if not frame.aim_valid or not frame.aim_pose.is_finite() or frame.aim_pose.basis.z.length_squared() < 0.001:
		cancel_input()
		return
	if _aiming and frame.move_stick.length() <= NEUTRAL:
		var was_valid := preview == Preview.VALID
		var shown := preview_point
		_aim(frame.aim_pose)
		if was_valid and preview == Preview.VALID and shown.distance_to(preview_point) <= RELEASE_TOLERANCE:
			_land(frame.origin_pose, preview_point)
		_clear_preview()
	elif frame.move_stick.y >= NEUTRAL:
		_aiming = true
		_aim(frame.aim_pose)
	else:
		cancel_input()


func _usable(frame: InputFrame) -> bool:
	return frame.tracking_valid and frame.move_stick.is_finite() and frame.turn_stick.is_finite() \
		and frame.origin_pose.is_finite() and is_instance_valid(_origin) and is_instance_valid(_eye) \
		and _origin.is_inside_tree() and _eye.is_inside_tree() and frame.origin_pose.is_equal_approx(_origin.global_transform) \
		and _eye.global_transform.is_finite() and _floor.ready()


func _remember_anchor() -> void:
	var feet := _floor.ground(_eye.global_position)
	if feet != _anchor and _floor.on_floor(feet) \
		and (not _anchor.is_finite() or not _floor.wall_between(_anchor, feet)):
		_anchor = feet


func _advance_relocation(pose: Transform3D) -> void:
	match _relocation:
		Relocation.QUEUED:
			_relocation = Relocation.COVERED
		Relocation.COVERED:
			var binding := _binding
			var floor_height := _floor.ground(pose.origin).y
			_relocation = Relocation.COMMITTING
			var destination: Destination = _resolve.call() if _resolve.is_valid() else null
			if _relocation != Relocation.COMMITTING:
				return
			_resolve = Callable()
			_relocation = Relocation.REVEAL
			if not destination or not _floor.ready() or _floor.map() != _map or not is_instance_valid(_origin) \
				or not is_instance_valid(_eye) or not pose.is_equal_approx(_origin.global_transform):
				return
			var from := destination.arrival_reference
			if from == Vector3.INF and binding == _binding:
				from = _floor.ground(_eye.global_position)
			if not _floor.reachable(from, destination.point):
				return
			pose = _face(pose, destination.facing_point - destination.point)
			_land(pose, destination.point, _floor.ground(pose.origin).y - floor_height)
			_applied = true
		Relocation.REVEAL:
			_finish_relocation()


func _finish_relocation() -> void:
	_resolve = Callable()
	_relocation = Relocation.IDLE
	relocation_finished.emit(_applied)


func _face(pose: Transform3D, toward: Vector3) -> Transform3D:
	var forward := -_eye.global_basis.z
	forward.y = 0.0
	toward.y = 0.0
	if toward.is_finite() and not toward.is_zero_approx() and not forward.is_zero_approx():
		return _pivot(pose, forward.signed_angle_to(toward, Vector3.UP))
	return pose


func _clear_preview() -> void:
	_aiming = false
	preview = Preview.HIDDEN
	preview_arc.clear()


func _pivot(pose: Transform3D, radians: float) -> Transform3D:
	var turn := Basis(Vector3.UP, radians)
	var head := _eye.global_position
	return Transform3D(turn * pose.basis, head + turn * (pose.origin - head))


func _land(pose: Transform3D, point: Vector3, floor_lift := 0.0) -> void:
	var offset := point - _eye.global_position
	offset.y = floor_lift
	pose.origin += offset
	_origin.global_transform = pose
	_anchor = point


func _step_walk(delta: float, frame: InputFrame) -> void:
	var stick := frame.move_stick.limit_length()
	if not is_finite(delta) or delta <= 0.0 or stick.length() <= NEUTRAL:
		return
	var forward := -_eye.global_basis.z
	forward.y = 0.0
	if forward.length_squared() < 0.01:
		forward = -frame.origin_pose.basis.z
		forward.y = 0.0
	forward = forward.normalized()
	var direction := forward * stick.y + forward.cross(Vector3.UP) * stick.x
	var from := _floor.ground(_eye.global_position)
	var wanted := from + direction * Walk.SPEED * minf(delta, MAX_WALK_DELTA)
	var to := _floor.walk_step(from, wanted)
	if to != from:
		_land(frame.origin_pose, to)
		vignette = stick.length() * 0.75


func _aim(pose: Transform3D) -> void:
	var start := pose.origin
	var ray := -pose.basis.z.normalized()
	var from := _floor.ground(_eye.global_position)
	preview = Preview.BLOCKED
	preview_arc = PackedVector3Array([start])
	preview_point = start
	if start.y <= from.y:
		return
	var target := _floor.pointer.hit(start, ray, true)
	if target and is_instance_valid(target.desk):
		var contact: Vector3 = target.contact(start, ray)
		if start.distance_to(contact) <= DESK_RANGE:
			var wall: Variant = _floor.obstruction(start, contact)
			preview_point = wall if wall != null else contact
			preview_arc.append(preview_point)
			if wall == null:
				# Startup laptops may have cached their approach before Walk synchronized.
				var lounge := target.desk as Lounge
				var approach := _floor.closest_point(lounge.approach) if lounge else target.approach
				if _can_teleport(from, approach):
					preview = Preview.VALID
					preview_point = approach
			return
	for step in range(1, 43):
		var t := step * ARC_STEP
		var next := start + ray * (ARC_SPEED * t) - Vector3.UP * (0.5 * ARC_GRAVITY * t * t)
		var landed := next.y <= from.y
		if landed:
			next = preview_point.lerp(next, (preview_point.y - from.y) / (preview_point.y - next.y))
		var hit: Variant = _floor.obstruction(preview_point, next)
		preview_point = hit if hit != null else next
		preview_arc.append(preview_point)
		if hit != null:
			return
		if landed:
			if _can_teleport(from, next):
				preview = Preview.VALID
			return


func _can_teleport(from: Vector3, to: Vector3) -> bool:
	return not _floor.wall_between(from, to) and _floor.reachable(from, to)
