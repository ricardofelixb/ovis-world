extends Node3D

var reply := preload("res://characters/reply_turn.gd").new()
var _twist := 0.0

const Gait = preload("res://characters/gait.gd")
const SessionState = preload("res://core/session.gd")
const State = preload("mascot_state.gd")
const Contact = preload("desk_contact.gd")
const Gaze = preload("gaze.gd")
const VARIATIONS := [&"coffee", &"stretch", &"glance"]

@export var input := State.new()
@onready var session: SessionState = get_node("/root/Session")
@onready var body: Node3D = $Rig
@onready var plane: Node3D = $Plane
@onready var tree: AnimationTree = $Tree
@onready var actions: AnimationPlayer = $Actions
var playback: AnimationNodeStateMachinePlayback
var contact: Contact
var gaze: Gaze
var previous: StringName
var elapsed := 0.0
var pose_time := 0.0
var _nod_remaining := 0.0
var _prepare_remaining := 0.0
var near := false
var rearm := 0.0
var wave_at := -INF


var gait: Gait:
	set(value):
		gait = value
		if contact:
			contact.cushion.visible = not (gait or contact.on_couch)
			if not gait:
				_rest_limbs()


func _rest_limbs() -> void:
	for side: String in [".L", ".R"]:
		for joint: String in ["thigh", "foot", "arm", "hand"]:
			contact.rig.reset_bone_pose(contact.rig.find_bone("DEF-" + joint + side))
		contact.rig.reset_bone_pose(contact.rig.find_bone("DEF-ear" + side + ".01"))


func _walk() -> void:
	var rig := contact.rig
	for i in 2:
		var side := 1 - i * 2
		var suffix := ".L" if i == 0 else ".R"
		var thigh := rig.find_bone("DEF-thigh" + suffix)
		var hoof := rig.find_bone("DEF-foot" + suffix)
		var rest := rig.get_bone_global_rest(hoof)
		var target := gait.foot(side, Vector3(side * 0.119, 0, 0.016)).translated_local(Vector3.UP * 0.061)
		var foot := rest.interpolate_with(target, gait.standing)
		var hip := rig.get_bone_global_rest(thigh).origin
		rig.set_bone_pose_rotation(thigh, Quaternion(hip.direction_to(rest.origin), hip.direction_to(foot.origin)))
		rig.set_bone_global_pose(hoof, foot)
		_swing_arm(rig, suffix, side)


func _swing_arm(rig: Skeleton3D, suffix: String, side: int) -> void:
	var swing := side * gait.swing
	var arm := rig.find_bone("DEF-arm" + suffix)
	var hang := Vector3(0.84 + swing * 0.46 - gait.tuck * 0.55, 0, side * (0.34 + gait.tuck * 0.58))
	var pose := Quaternion.from_euler(hang * gait.standing)
	if gait.grab > 0.0:
		# Hoof down on the edge, whatever height the body has got to.
		var edge := gait.body.affine_inverse() * (gait.ledge + Vector3(0.12 * side, 0, 0))
		var rest := rig.get_bone_global_rest(arm).origin.direction_to(
			rig.get_bone_global_rest(rig.find_bone("DEF-hand" + suffix)).origin)
		var shoulder := rig.get_bone_global_pose(arm).origin
		var parent := rig.get_bone_global_pose(rig.get_bone_parent(arm)).basis.get_rotation_quaternion()
		pose = pose.slerp(parent.inverse() * Quaternion(rest, shoulder.direction_to(edge)), gait.grab)
	rig.set_bone_pose_rotation(arm, pose)
	rig.set_bone_pose_rotation(rig.find_bone("DEF-hand" + suffix), Quaternion(Vector3.RIGHT, -0.32 * gait.standing))
	var ear := rig.find_bone("DEF-ear" + suffix + ".01")
	rig.set_bone_pose_rotation(ear, Quaternion(Vector3.BACK, side * (0.22 * gait.spring - 0.1 * gait.standing)))


func _ready() -> void:
	var rig := $Rig/SheepRig/Skeleton3D as Skeleton3D
	gaze = Gaze.new(self, rig)
	if get_parent().name == &"seat_mascot":
		contact = Contact.new(self, rig)
	_configure_shadow_layers()
	tree.tree_root = _state_machine()
	tree.active = true
	playback = tree.get("parameters/playback")
	advance(0)


# Keep animated character meshes on layer 2 so distant static room lights do not
# re-render their cached shadow maps every frame, and cast from LOD2 only.
func _configure_shadow_layers() -> void:
	const SKIP_SHADOW := [&"SK_Fleece", &"SK_Fleece_LOD1", &"SK_Detail", &"SK_Detail_LOD1",
		&"SK_EyeLeft", &"SK_EyeRight", &"SK_Face"]
	for node in find_children("*", "MeshInstance3D", true, false):
		var mesh := node as MeshInstance3D
		mesh.layers = 2
		if mesh.name in SKIP_SHADOW:
			mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


func _state_machine() -> AnimationNodeStateMachine:
	var machine := AnimationNodeStateMachine.new()
	var typing := AnimationNodeBlendSpace1D.new()
	typing.min_space = 0
	typing.sync = true
	for key in actions.get_animation_list():
		var clip := AnimationNodeAnimation.new()
		clip.animation = key
		match key:
			&"type_slow": typing.add_blend_point(clip, 0, -1, key)
			&"type_medium": typing.add_blend_point(clip, 0.5, -1, key)
			&"type_fast": typing.add_blend_point(clip, 1, -1, key)
			&"celebrate":
				var cheer := AnimationNodeBlendSpace1D.new()
				cheer.min_space = 0
				var rest := AnimationNodeAnimation.new()
				rest.animation = &"still"
				cheer.add_blend_point(rest, 0, -1, &"rest")
				cheer.add_blend_point(clip, 1, -1, &"cheer")
				machine.add_node(key, cheer)
			_: machine.add_node(key, clip)
	machine.add_node(&"typing", typing)
	var fade := AnimationNodeStateMachineTransition.new()
	fade.xfade_time = 0.14
	for source in machine.get_node_list():
		for target in machine.get_node_list():
			if source != target and source not in [&"Start", &"End"] and target not in [&"Start", &"End"]:
				machine.add_transition(source, target, fade)
	return machine


func _process(delta: float) -> void:
	advance(delta)


func set_listening(on: bool) -> void:
	if input.listening == on:
		return
	input.listening = on
	if on:
		_nod_remaining = 0.0
		input.nodding = false
		_prepare_remaining = 0.0
		input.preparing = false


func is_listening() -> bool:
	return input.listening


func set_preparing(seconds: float) -> void:
	if session and session.reduced_motion:
		_prepare_remaining = 0.0
		input.preparing = false
		return
	_prepare_remaining = maxf(0.0, seconds)
	input.preparing = _prepare_remaining > 0.0


func is_preparing() -> bool:
	return input.preparing


func acknowledge_send() -> void:
	if session and session.reduced_motion:
		return
	if actions and actions.has_animation(&"nod"):
		_nod_remaining = actions.get_animation(&"nod").length
		input.nodding = _nod_remaining > 0.0


func advance(delta: float) -> void:
	if _nod_remaining > 0.0:
		_nod_remaining = maxf(0.0, _nod_remaining - delta)
		input.nodding = _nod_remaining > 0.0
	var new_finish := input.state != previous and input.state == &"done-unseen"
	if (session and session.reduced_motion) or input.listening or input.speaking_envelope > 0.0 \
		or new_finish or input.state in [&"working", &"blocked", &"offline", &"invalid"]:
		_prepare_remaining = 0.0
		input.preparing = false
	elif _prepare_remaining > 0.0:
		_prepare_remaining = maxf(0.0, _prepare_remaining - delta)
		input.preparing = _prepare_remaining > 0.0
	if input.state != previous:
		elapsed = 0
		wave_at = -INF
		previous = input.state
	rearm = maxf(0, rearm - delta)
	if input.user_distance > 6:
		rearm = 0
		wave_at = -INF
	var inside := input.user_distance <= 4
	if input.state == &"blocked" and inside and not near and rearm <= 0:
		wave_at = maxf(elapsed, actions.get_animation(&"flag").length)
		rearm = 60
	near = inside and input.state == &"blocked"
	if reply.speaking or reply.engaged:
		if session.reduced_motion:
			reply.reset(self)
		else:
			reply.advance(self, &"sheep", delta)
		body.rotation.z = 0.0 if reply.seated else reply.tilt * .45
		body.position.y = reply.lift
	var pose := &"sit" if gait else _pose()
	_play(pose, delta)
	# Only the chest follows a seated reply; no clip rotates this bone.
	if reply.twist != 0.0 or _twist != 0.0:
		_twist = reply.twist
		var rig := gaze.face.get_parent() as Skeleton3D
		rig.set_bone_pose_rotation(rig.find_bone("DEF-spine.03"), Quaternion(Vector3.UP, _twist))
	gaze.advance(input, pose, delta, reply)
	if contact:
		contact.advance(pose, pose_time, input.intensity, delta)
		if gait:
			for arm in contact.arms:
				arm.active = false
				arm.influence = 0.0
			gaze.look.influence = 0.0
			gaze.eyes.position = Gaze.FORWARD
			_walk()
	elapsed += delta
	pose_time += delta


func _play(pose: StringName, delta: float) -> void:
	var current := playback.get_current_node()
	if current != pose:
		pose_time = 0
		# travel queues behind an unfinished fade. Never queue stale input.
		if pose == &"still" or not playback.get_fading_from_node().is_empty():
			playback.start(pose)
		else:
			playback.travel(pose)
	tree.set("parameters/typing/blend_position", clampf(input.intensity, 0, 1))
	tree.set("parameters/celebrate/blend_position", 0.25 if session.reduced_motion else 1.0)
	tree.advance(delta)
	plane.visible = pose == &"celebrate" and not session.reduced_motion and pose_time >= 0.53
	if plane.visible:
		var t := pose_time - 0.53
		plane.position = Vector3(0.32 + t * 1.14, 0.53 + 0.86 * t - 0.79 * t * t, 0.24 + t * 0.24)
		plane.rotation = Vector3(0.47, -0.2, 0.62 - t * 1.14)


func _pose() -> StringName:
	if input.state not in [&"offline", &"invalid"]:
		if reply.engaged:
			return &"speak"
		if input.listening:
			return &"listen"
		if _nod_remaining > 0.0:
			return &"nod"
		if input.preparing and input.state in [&"idle", &"done-unseen"]:
			return &"thinking"
	match input.state:
		&"working": return &"typing" if input.intensity > 0 else &"thinking"
		&"blocked":
			if elapsed < actions.get_animation(&"flag").length:
				return &"flag"
			return &"wave" if elapsed - wave_at < actions.get_animation(&"wave").length else &"patient"
		&"done-unseen":
			var finish := actions.get_animation(&"celebrate").length
			if elapsed < finish:
				return &"celebrate"
			return &"coffee" if elapsed - finish < actions.get_animation(&"coffee").length else &"sit"
		&"listening": return &"listen"
		&"nod": return &"nod" if elapsed < actions.get_animation(&"nod").length else &"sit"
		&"idle":
			if input.speaking_envelope > 0:
				return &"speak"
			var variation: StringName = VARIATIONS[floori(elapsed / 12) % VARIATIONS.size()]
			var phase := fmod(elapsed, 12) - 1.0
			return variation if phase >= 0 and phase < actions.get_animation(variation).length else &"sit"
		_: return &"still"
