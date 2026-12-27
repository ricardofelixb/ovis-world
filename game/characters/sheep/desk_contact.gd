extends RefCounted

# Offsets from the hand pivots to the sole and forward split of the felt hoof.
const GRIP := Vector3(-0.03, -0.018, 0.088)
const LOWERED := deg_to_rad(-96.0)
var seat: Node3D
var keys: Node3D
var flag: Node3D
var lowered := LOWERED
var mug: Node3D
var handle: Node3D
var coaster: Transform3D
var arms: Array[TwoBoneIK3D] = []
var _targets: Array[Marker3D] = []
var rig: Skeleton3D
var phase := 0.0
var _typing_blend := 0.0
var pitches := [0.0, 0.0] as Array[float]
var cushion: MeshInstance3D
## A couch brings its own cushion, and a laptop whose lid the paws keep clear of.
var on_couch := false
var _laptop: Node3D
var _last_cushion := -1.0


func _init(body: Node3D, skeleton: Skeleton3D) -> void:
	seat = body
	rig = skeleton
	flag = seat.get_node("../../flag")
	lowered = flag.rotation.z if not is_zero_approx(flag.rotation.z) else LOWERED
	keys = seat.get_node("../../keyboard/home")
	mug = seat.get_node("../../mug")
	handle = mug.get_node("handle")
	coaster = mug.transform
	# Keep dynamic desk props on layer 2 so sipping or flagging never invalidates
	# distant static room shadow maps.
	for prop: Node3D in [flag, mug]:
		for mesh: Node in prop.find_children("*", "MeshInstance3D", true, false):
			if mesh is MeshInstance3D:
				(mesh as MeshInstance3D).layers = 2
	for side: String in ["L", "R"]:
		var ik := TwoBoneIK3D.new()
		var target := Marker3D.new()
		var pole := Marker3D.new()
		seat.add_child(target)
		seat.add_child(pole)
		pole.position = Vector3(0.36 if side == "L" else -0.36, 0.06, 0.12)
		rig.add_child(ik)
		ik.set_setting_count(1)
		ik.set_root_bone_name(0, "DEF-arm." + side)
		ik.set_middle_bone_name(0, "DEF-forearm." + side)
		ik.set_end_bone_name(0, "DEF-hand." + side)
		ik.set_target_node(0, ik.get_path_to(target))
		ik.set_pole_node(0, ik.get_path_to(pole))
		ik.modification_processed.connect(_level_wrist.bind(arms.size()))
		arms.append(ik)
		_targets.append(target)
	_pad()
	on_couch = seat.get_node("../..").has_meta(&"couch")
	cushion.visible = not on_couch
	_laptop = seat.get_node_or_null("../../Laptop") as Node3D


func _level_wrist(i: int) -> void:
	var ik := arms[i]
	var forearm := rig.get_bone_global_pose(ik.get_middle_bone(0))
	var pitch := Quaternion(Vector3.RIGHT, pitches[i])
	rig.set_bone_pose_rotation(ik.get_end_bone(0), forearm.basis.get_rotation_quaternion().inverse() * pitch)


func advance(pose: StringName, time: float, intensity: float, delta: float) -> void:
	if not flag.get_meta(&"flag_animating", false):
		var flagged: bool = flag.get_meta(&"raised", false)
		var up := pose in [&"flag", &"wave", &"patient"] or flagged
		var target_flag := 0.0 if up else lowered
		if not is_equal_approx(flag.rotation.z, target_flag):
			flag.rotation.z = move_toward(flag.rotation.z, target_flag, absf(lowered) * delta / 0.24)
	var sip := pose == &"coffee"
	var typing := pose == &"typing"
	_typing_blend = move_toward(_typing_blend, 1.0 if typing else 0.0, delta * 8.0) if delta > 0.0 else (1.0 if typing else 0.0)
	if typing:
		phase += delta * lerpf(0.83, 2.5, clampf(intensity, 0, 1))
	var lift := smoothstep(0.5, 1.25, time) * (1 - smoothstep(1.8, 2.6, time)) if sip else 0.0
	var grip := smoothstep(0, 0.5, time) * (1 - smoothstep(2.6, 3, time)) if sip else 0.0
	var target_mug := coaster
	if lift > 0.0:
		var drink := Transform3D(Basis(Vector3.UP, -1.85) * Basis(Vector3.RIGHT, 0.23), Vector3(0.038, 0.315, 0.30))
		target_mug = coaster.interpolate_with(seat.get_parent_node_3d().transform * drink, lift)
	if not mug.transform.is_equal_approx(target_mug):
		mug.transform = target_mug
	# A couch pet talking takes its paws off the laptop and holds them by its sides.
	var talking := on_couch and pose == &"speak"
	var back: float = _laptop.call(&"paw_guard") if _laptop else 0.0
	if talking:
		back = 0.14
	for i in 2:
		var ik := arms[i]
		var side := 1 - 2 * i
		var stroke := 0.5 * (1 + side * cos(TAU * phase)) * _typing_blend
		var sole := Vector3(-side * 0.0395, -0.0526, 0.0594)
		# Rock the wrist about the toe rather than sliding the contact across the key.
		pitches[i] = deg_to_rad(18) * stroke
		var key := seat.to_local(keys.to_global(Vector3(side * (0.14 if talking else 0.09), .004 * stroke, -back)))
		var wrist := key - sole.rotated(Vector3.RIGHT, pitches[i])
		if i == 0:
			wrist = wrist.lerp(seat.to_local(handle.global_position) - GRIP, grip)
		var target := _targets[i]
		target.position = wrist
		var shoulder := rig.get_bone_global_pose(ik.get_root_bone(0)).origin
		var toss := pose == &"celebrate" and time >= 0.31 and time < 1.06
		var free := toss or pose == &"stretch" or pose == &"speak" and not on_couch or (i == 1 and pose in [&"wave", &"flag"])
		var reachable := shoulder.distance_to(wrist) < 0.262
		ik.influence = move_toward(ik.influence, 1.0 if reachable and not free else 0.0, delta * 8)
		ik.active = ik.influence > 0
	var pad_depth := 0.8 + 0.18 * (1.0 - lift)
	if not is_equal_approx(pad_depth, _last_cushion):
		_last_cushion = pad_depth
		cushion.set_blend_shape_value(0, pad_depth)


# A compressible felt pad at the stool socket, independent of the static desk LODs.
func _pad() -> void:
	var sphere := SphereMesh.new()
	sphere.radial_segments = 32
	sphere.rings = 8
	var arrays := sphere.get_mesh_arrays()
	var shape := []
	shape.resize(Mesh.ARRAY_MAX)
	var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	for i in points.size():
		points[i].y *= 0.23
	shape[Mesh.ARRAY_VERTEX] = points
	shape[Mesh.ARRAY_NORMAL] = arrays[Mesh.ARRAY_NORMAL]
	shape[Mesh.ARRAY_TANGENT] = arrays[Mesh.ARRAY_TANGENT]
	var pad := ArrayMesh.new()
	pad.blend_shape_mode = Mesh.BLEND_SHAPE_MODE_NORMALIZED
	pad.add_blend_shape("Seated")
	pad.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [shape])
	cushion = MeshInstance3D.new()
	cushion.mesh = pad
	cushion.scale = Vector3(0.38, 0.013, 0.38)
	var felt := StandardMaterial3D.new()
	felt.albedo_color = Color("734335")
	cushion.material_override = felt
	seat.add_child(cushion)
