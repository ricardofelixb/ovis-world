extends RefCounted

const State = preload("mascot_state.gd")
const FORWARD := Vector3(0, 0.507, 2)
var eyes: Marker3D
var head := Marker3D.new()
var posed_head := BoneAttachment3D.new()
var screen: Node3D
var trail: Array[Vector4] = []
var clock := 0.0
var fixation := 0.0
var offset := Vector3.ZERO
var blink_in := randf_range(1.5, 4)
var speaking := false
var face: MeshInstance3D
var look := LookAtModifier3D.new()
var _jaw_idx := -1
var _blink_idx := PackedInt32Array()
var _wide_idx := PackedInt32Array()
var _squint_idx := PackedInt32Array()
var _press_idx := PackedInt32Array()
var _smile_idx := PackedInt32Array()


func _init(body: Node3D, rig: Skeleton3D) -> void:
	face = rig.get_node("SK_Face")
	_jaw_idx = face.find_blend_shape_by_name("jawOpen")
	for side: String in ["Left", "Right"]:
		_blink_idx.append(face.find_blend_shape_by_name("eyeBlink" + side))
		_wide_idx.append(face.find_blend_shape_by_name("eyeWide" + side))
		_smile_idx.append(face.find_blend_shape_by_name("mouthSmile" + side))
		_squint_idx.append(face.find_blend_shape_by_name("eyeSquint" + side))
		_press_idx.append(face.find_blend_shape_by_name("mouthPress" + side))
	eyes = body.get_node("Gaze")
	screen = body.get_node_or_null("../../monitor_surface")
	body.add_child(head)
	head.position = FORWARD
	rig.add_child(look)
	rig.move_child(look, 0)
	look.bone_name = "DEF-head"
	# Keep the final gaze pose after the skeleton restores its animation bones.
	posed_head.bone_name = look.bone_name
	rig.add_child(posed_head)
	look.forward_axis = SkeletonModifier3D.BONE_AXIS_PLUS_Z
	look.target_node = look.get_path_to(head)
	for modifier: LookAtModifier3D in [look, rig.get_node("LookL"), rig.get_node("LookR")]:
		modifier.use_angle_limitation = true
		modifier.primary_limit_angle = deg_to_rad(48 if modifier == look else 27)
		modifier.secondary_limit_angle = deg_to_rad(18)


func advance(input: State, pose: StringName, delta: float) -> void:
	var reading := input.state == &"working"
	_expression(pose, input.speaking_envelope, delta, reading)
	if pose == &"still":
		trail.clear()
		eyes.position = FORWARD
		head.position = FORWARD
		look.influence = 0
		return
	var target := FORWARD
	if reading:
		target = Vector3(0, .32, .63)
		if screen:
			var row := 0.16 - clampi(input.cursor_row, 0, 23) * 0.014
			target = eyes.get_parent_node_3d().to_local(screen.to_global(Vector3(0, row, 0)))
	elif input.user_distance <= 2.5 or input.speaking_envelope > 0:
		target = eyes.get_parent_node_3d().to_local(input.user_position)
	elif pose == &"glance":
		target = Vector3(2, 0.95, 2)
	elif input.state == &"blocked":
		target = Vector3(-0.56, 0.55, 1.28)
	if reading:
		fixation -= delta
		if fixation <= 0:
			fixation = randf_range(0.21, 0.53)
			var step := randf_range(0.006, 0.024)
			offset = Vector3(step if offset.x <= 0 else -step, randf_range(-0.005, 0.005), 0)
	var aim := target + offset if reading else target
	eyes.position = eyes.position.lerp(aim, 1 - exp(-60 * delta))
	if delta <= 0:
		return
	clock += delta
	# Keep the chin over the keys while the eyes follow the current line.
	if reading:
		target.y = lerpf(.2, target.y, .2)
	trail.append(Vector4(target.x, target.y, target.z, clock))
	while trail.size() > 1 and trail[1].w <= clock - 0.1199:
		trail.pop_front()
	var delayed := trail[0]
	if delayed.w <= clock - 0.1199:
		var follow := 1 - exp(-15 * delta)
		head.position = head.position.lerp(Vector3(delayed.x, delayed.y, delayed.z), follow)
		look.influence = lerpf(look.influence, .93 if reading else .72, follow)


func _expression(pose: StringName, voice: float, delta: float, reading: bool) -> void:
	var still := pose == &"still"
	voice = 0 if still else clampf(voice, 0, 1)
	if speaking and voice == 0:
		blink_in = 0.24
	speaking = voice > 0
	blink_in -= 0.0 if still else delta
	if blink_in < -0.11:
		blink_in = exp(randfn(1.36, 0.35))
	var closed := 0.0 if still else 1 - smoothstep(0, 0.1, absf(blink_in))
	var focus := .30 if pose == &"typing" else .23 if reading else 0.0
	var wide := 0.6 if pose == &"listen" else 0.0
	var smile := 0.94 if pose == &"celebrate" else 0.0
	if _jaw_idx >= 0:
		face.set_blend_shape_value(_jaw_idx, voice)
	for i in 2:
		if _blink_idx[i] >= 0:
			face.set_blend_shape_value(_blink_idx[i], closed)
		if _wide_idx[i] >= 0:
			face.set_blend_shape_value(_wide_idx[i], wide)
		if _squint_idx[i] >= 0:
			face.set_blend_shape_value(_squint_idx[i], focus * (1 - closed))
		if _press_idx[i] >= 0:
			face.set_blend_shape_value(_press_idx[i], focus * (1 - voice))
		if _smile_idx[i] >= 0:
			face.set_blend_shape_value(_smile_idx[i], smile)
