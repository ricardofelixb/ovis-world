extends RefCounted

const ReplyTurn = preload("res://characters/reply_turn.gd")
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
var _shapes: Dictionary[StringName, PackedInt32Array] = {}
var _still := false
var _focus := 0.0
var _press := 0.0


func _init(body: Node3D, rig: Skeleton3D) -> void:
	face = rig.get_node("SK_Face")
	for key: String in ["jawOpen", "mouthClose", "mouthFunnel", "mouthPucker", "browInnerUp",
			"viseme_A", "viseme_E", "viseme_O", "viseme_U"]:
		_shapes[key] = PackedInt32Array([face.find_blend_shape_by_name(key)])
	for key: String in ["eyeBlink", "eyeWide", "eyeSquint", "mouthSmile", "mouthPress",
			"mouthStretch", "mouthLowerDown", "mouthUpperUp", "cheekSquint"]:
		_shapes[key] = PackedInt32Array([face.find_blend_shape_by_name(key + "Left"),
			face.find_blend_shape_by_name(key + "Right")])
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


func advance(input: State, pose: StringName, delta: float, reply: ReplyTurn) -> void:
	var reading := (input.state == &"working" or (input.preparing and input.state in [&"idle", &"done-unseen"])) \
		and not input.listening and not input.nodding and (not reply.engaged or reply.glance)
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
	elif reply.engaged:
		target = Vector3(0, .32, .63) if reply.glance else reply.focus
	elif input.listening or input.nodding or input.user_distance <= 2.5 or input.speaking_envelope > 0:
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


func _shape(key: StringName, amount: float) -> void:
	for index in _shapes[key]:
		if index >= 0:
			face.set_blend_shape_value(index, amount)


func _jaw(voice: float) -> void:
	_shape(&"jawOpen", voice)
	_shape(&"mouthPress", maxf(_focus * (1 - voice), .32 * _press))


func set_speaking(voice: float, bands: Vector4, press: float, reduced: bool) -> void:
	if _still:
		return
	_press = press
	_jaw(voice)
	# Let the lips seal over the releasing vowel. A more open back vowel
	# shifts from pursed U toward O; fricatives expose the upper teeth.
	bands *= 1.0 - press
	var rounded := bands.x
	var spread := minf(1, bands.z + .7 * bands.w)
	var stress := 0.0 if reduced else smoothstep(.42, .95, voice)
	_shape(&"viseme_U", rounded * (.5 - .35 * voice))
	_shape(&"viseme_O", rounded * (.2 + .35 * voice))
	_shape(&"viseme_A", .55 * bands.y)
	_shape(&"viseme_E", .48 * spread)
	_shape(&"mouthFunnel", .38 * rounded)
	_shape(&"mouthPucker", .3 * rounded)
	_shape(&"mouthStretch", .35 * spread)
	_shape(&"mouthLowerDown", .22 * spread)
	_shape(&"mouthUpperUp", .15 * bands.y + .32 * bands.w)
	_shape(&"mouthClose", .85 * press)
	_shape(&"cheekSquint", .13 * stress)
	_shape(&"browInnerUp", .16 * stress)


func _expression(pose: StringName, voice: float, delta: float, reading: bool) -> void:
	var still := pose == &"still"
	if still and not _still:
		set_speaking(0, Vector4.ZERO, 0, false)
	_still = still
	voice = 0 if still else clampf(voice, 0, 1)
	if speaking and voice == 0:
		blink_in = 0.24
	speaking = voice > 0
	blink_in -= 0.0 if still else delta
	if blink_in < -0.11:
		blink_in = exp(randfn(1.36, 0.35))
	var closed := 0.0 if still else 1 - smoothstep(0, 0.1, absf(blink_in))
	_focus = .30 if pose == &"typing" else .23 if reading else 0.0
	_jaw(voice)
	_shape(&"eyeBlink", closed)
	_shape(&"eyeWide", 0.0)
	_shape(&"eyeSquint", _focus * (1 - closed))
	_shape(&"mouthSmile", .94 if pose == &"celebrate" else 0.0)
