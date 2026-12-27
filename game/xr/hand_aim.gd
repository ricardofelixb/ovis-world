extends RefCounted
## Optional, read-only fallback. Aim along the hand instead of the fingertip
## so closing the pinch doesn't swing the ray towards the thumb.

const Reader = preload("reading/reader.gd")
const TRACKED := XRHandTracker.HAND_JOINT_FLAG_POSITION_VALID | XRHandTracker.HAND_JOINT_FLAG_POSITION_TRACKED
const WRIST := XRHandTracker.HAND_JOINT_WRIST
const KNUCKLE := XRHandTracker.HAND_JOINT_INDEX_FINGER_PHALANX_PROXIMAL
const INDEX := XRHandTracker.HAND_JOINT_INDEX_FINGER_TIP
const THUMB := XRHandTracker.HAND_JOINT_THUMB_TIP


static func sample(origin: Node3D, closed: bool) -> Reader.Aim:
	var hand := XRServer.get_tracker(&"/user/hand_tracker/right") as XRHandTracker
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
	var space := origin.global_transform * XRServer.get_reference_frame()
	return Reader.Aim.new(space * (knuckle * XRServer.world_scale), space.basis * wrist.direction_to(knuckle),
		gap < (0.04 if closed else 0.021), hand.name)
