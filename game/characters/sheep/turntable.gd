extends RefCounted

const ANGLES: Dictionary[String, float] = {"front": 0, "quarter": 36, "profile": 90, "back": 180}


static func pose(pet: Node3D, expression: String) -> void:
	var rig := pet.get_node("Rig/SheepRig/Skeleton3D") as Skeleton3D
	var face := rig.get_node("SK_Face") as MeshInstance3D
	var gaze := pet.get_node("Gaze") as Marker3D
	var keys: Dictionary[String, float] = {}
	var angles: Dictionary[String, Vector3] = {}
	match expression:
		"happy":
			keys = {"mouthSmile": 0.92, "jawOpen": 0.8, "cheekSquint": 0.7, "eyeSquint": 0.45}
			angles = {"head": Vector3(-7, 0, -8), "ear.L.01": Vector3(0, 0, 22), "ear.R.01": Vector3(0, 0, -22)}
		"patient":
			keys = {"eyeBlink": 1.0, "mouthSmile": 0.4, "browInnerUp": 0.3}
			angles = {"head": Vector3(7, 0, 4)}
		"listening":
			keys = {"browOuterUpLeft": 0.95, "eyeWide": 0.9, "viseme_U": 0.75}
			angles = {"head": Vector3(-3, 9, 13), "ear.L.01": Vector3(0, -10, 44)}
			gaze.position = Vector3(0.8, 0.78, 2)
		"thinking":
			keys = {"browDownRight": 0.92, "browOuterUpLeft": 0.8, "mouthLeft": 0.5, "mouthPucker": 0.65}
			angles = {"head": Vector3(3, -9, -7), "ear.R.02": Vector3(0, 0, 19)}
			gaze.position = Vector3(-0.95, 1.16, 2)
		"raised":
			for side: String in ["L", "R"]:
				var sign_x := 1 if side == "L" else -1
				var lift := Quaternion(Vector3.BACK, -1.29 * sign_x) * Quaternion(Vector3.RIGHT, -2.25)
				rig.set_bone_pose_rotation(rig.find_bone("DEF-arm." + side), lift)
				angles["forearm." + side] = Vector3(-22, 0, 0)
		"turned":
			angles["head"] = Vector3(0, 70, 0)
			gaze.position = Vector3(2, 0.507, 0.72)
	for bone in angles:
		rig.set_bone_pose_rotation(rig.find_bone("DEF-" + bone), Quaternion.from_euler(angles[bone] * PI / 180))
	for key in keys:
		var index := face.find_blend_shape_by_name(key)
		if index >= 0:
			face.set_blend_shape_value(index, keys[key])
		else:
			for side: String in ["Left", "Right"]:
				face.set_blend_shape_value(face.find_blend_shape_by_name(key + side), keys[key])


static func prepare(view: Viewport, shot: Dictionary) -> Camera3D:
	var sheep := load("res://characters/sheep/sheep.tscn") as PackedScene
	var studio := Node3D.new()
	view.add_child(studio)
	var camera := Camera3D.new()
	studio.add_child(camera)
	camera.name = str(shot.camera)
	var angle := str(shot.camera).trim_prefix("shot_")
	var sheet := angle == "expressions"
	var night: bool = shot.time == 23
	var env := Environment.new()
	camera.environment = env
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color("223451" if night else "9da7a9")
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color("e4e5ff" if night else "fceadd")
	env.ambient_light_energy = 0.55
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.tonemap_white = 5.0
	env.tonemap_exposure = 0.69
	env.ssao_enabled = true
	env.ssao_radius = 0.095
	env.ssao_intensity = 3.0
	env.ssao_light_affect = 0.62
	var rim := DirectionalLight3D.new()
	studio.add_child(rim)
	rim.rotation_degrees = Vector3(-38, 138, 0)
	rim.light_color = Color("98beff" if night else "fff0d1")
	rim.light_energy = 0.64
	rim.shadow_enabled = true
	var key: Light3D = OmniLight3D.new() if night else DirectionalLight3D.new()
	studio.add_child(key)
	key.position = Vector3(-0.43, 0.96, 1.02)
	key.rotation_degrees = Vector3(-38, -32, 0)
	key.light_color = Color("ffb570" if night else "fff5e9")
	key.light_energy = 2.4 if night else 1.65
	key.light_size = 0.032 if night else 0.9
	if key is DirectionalLight3D:
		(key as DirectionalLight3D).directional_shadow_max_distance = 12.0
	key.shadow_enabled = true
	key.shadow_normal_bias = 0.7
	view.use_taa = true
	var target := Vector3(0, 0.411, 0)
	camera.fov = 30
	camera.position = Vector3(0, 0.68, 1.92)
	if sheet:
		camera.projection = Camera3D.PROJECTION_ORTHOGONAL
		camera.size = 1.92
		camera.position = Vector3(0, 0.42, 2)
		var poses := ["neutral", "happy", "patient", "listening", "thinking", "raised"]
		for i in poses.size():
			var pet := sheep.instantiate() as Node3D
			studio.add_child(pet)
			pet.position = Vector3((i % 3 - 1) * 1.08, 0.48 if i < 3 else -0.48, 0)
			pose(pet, str(poses[i]))
	else:
		var floor_mesh := MeshInstance3D.new()
		var plane := PlaneMesh.new()
		plane.size = Vector2(400, 400)
		floor_mesh.mesh = plane
		var felt := StandardMaterial3D.new()
		felt.albedo_color = Color("28334b" if night else "596769")
		felt.roughness = 0.94
		floor_mesh.material_override = felt
		studio.add_child(floor_mesh)
		var pet := sheep.instantiate() as Node3D
		studio.add_child(pet)
		if ANGLES.has(angle):
			pet.rotation_degrees.y = ANGLES[angle]
		pose(pet, angle)
		match angle:
			"face":
				target = Vector3(0, 0.504, 0.18)
				camera.position = Vector3(0.12, 0.53, 0.94)
			"hoof":
				target = Vector3(0.08, 0.179, 0.225)
				camera.position = Vector3(0.29, 0.22, 0.68)
			"distance":
				camera.position = target + Vector3.BACK * 10
				camera.fov = 52
			"raised": camera.position.z = 2.2
	camera.look_at(target)
	camera.make_current()
	return camera
