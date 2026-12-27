extends RefCounted
## Aim along the hand instead of the fingertip
## so closing the pinch doesn't swing the ray towards the thumb.

const Reader = preload("reading/reader.gd")
const TRACKED := XRHandTracker.HAND_JOINT_FLAG_POSITION_VALID | XRHandTracker.HAND_JOINT_FLAG_POSITION_TRACKED
const WRIST := XRHandTracker.HAND_JOINT_WRIST
const KNUCKLE := XRHandTracker.HAND_JOINT_INDEX_FINGER_PHALANX_PROXIMAL
const INDEX := XRHandTracker.HAND_JOINT_INDEX_FINGER_TIP
const THUMB := XRHandTracker.HAND_JOINT_THUMB_TIP
const MIDDLE := XRHandTracker.HAND_JOINT_MIDDLE_FINGER_TIP
const HOLD := 0.12

var ray: Reader.Aim
var held := 0.0
var middle := false
var middle_click := false
var click := false
var released := false
var push := 0.0
var _start := Vector3.ZERO
var _forward := Vector3.ZERO
var _middle_ready := false
var _name: StringName


func _init(side: StringName) -> void:
	_name = side


func reset() -> void:
	ray = null
	held = 0.0
	middle = false
	middle_click = false
	click = false
	released = false
	push = 0.0
	_middle_ready = false


func sample(origin: Node3D, eye: Camera3D, delta: float) -> void:
	var was_middle := middle
	var next := _aim(origin)
	if not next or (not ray and next.pressed) or (middle and (next.pressed or not ray)) \
			or (was_middle and next.pressed) or (middle and ray.pressed):
		reset()
		return
	middle_click = middle and not was_middle
	click = next.pressed and not ray.pressed
	released = held >= HOLD and not next.pressed
	ray = next
	held = held + delta if ray.pressed else 0.0
	# Measure in tracking space so walking never feeds back into the gesture.
	var local := origin.to_local(ray.origin)
	if click:
		_start = local
		_forward = -eye.basis.z
		_forward.y = 0
		_forward = _forward.normalized()
	push = clampf((local - _start).dot(_forward) / 0.2, 0, 1) if ray.pressed else 0.0


func _aim(origin: Node3D) -> Reader.Aim:
	var hand := XRServer.get_tracker(_name) as XRHandTracker
	if not hand or not hand.has_tracking_data or hand.hand_tracking_source in [
		XRHandTracker.HAND_TRACKING_SOURCE_CONTROLLER, XRHandTracker.HAND_TRACKING_SOURCE_NOT_TRACKED]:
		return null
	for joint: XRHandTracker.HandJoint in [WRIST, KNUCKLE, INDEX, THUMB]:
		if (hand.get_hand_joint_flags(joint) & TRACKED) != TRACKED or not hand.get_hand_joint_transform(joint).origin.is_finite():
			return null
	var wrist := hand.get_hand_joint_transform(WRIST).origin
	var knuckle := hand.get_hand_joint_transform(KNUCKLE).origin
	var gap := hand.get_hand_joint_transform(THUMB).origin.distance_to(hand.get_hand_joint_transform(INDEX).origin)
	if wrist.distance_to(knuckle) < 0.035 or wrist.distance_to(knuckle) > 0.2 or gap > 0.22:
		return null
	# An index-only source can still point. A missing middle joint must
	# never look like releasing a voice recording.
	if (hand.get_hand_joint_flags(MIDDLE) & TRACKED) == TRACKED:
		var distance := hand.get_hand_joint_transform(THUMB).origin.distance_to(hand.get_hand_joint_transform(MIDDLE).origin)
		if not is_finite(distance) or distance > 0.22:
			return null
		if distance >= 0.04:
			_middle_ready = true
		middle = _middle_ready and distance < (0.04 if middle else 0.021)
	elif middle:
		return null
	else:
		_middle_ready = false
	var space := origin.global_transform * XRServer.get_reference_frame()
	return Reader.Aim.new(space * (knuckle * XRServer.world_scale), space.basis * wrist.direction_to(knuckle),
		gap < (0.04 if not ray or ray.pressed else 0.021), hand.name)
