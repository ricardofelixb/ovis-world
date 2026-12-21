extends "res://tests/case.gd"

const SHAPES := "browDownLeft browDownRight browInnerUp browOuterUpLeft browOuterUpRight cheekPuff cheekSquintLeft cheekSquintRight eyeBlinkLeft eyeBlinkRight eyeLookDownLeft eyeLookDownRight eyeLookInLeft eyeLookInRight eyeLookOutLeft eyeLookOutRight eyeLookUpLeft eyeLookUpRight eyeSquintLeft eyeSquintRight eyeWideLeft eyeWideRight jawForward jawLeft jawOpen jawRight mouthClose mouthDimpleLeft mouthDimpleRight mouthFrownLeft mouthFrownRight mouthFunnel mouthLeft mouthLowerDownLeft mouthLowerDownRight mouthPressLeft mouthPressRight mouthPucker mouthRight mouthRollLower mouthRollUpper mouthShrugLower mouthShrugUpper mouthSmileLeft mouthSmileRight mouthStretchLeft mouthStretchRight mouthUpperUpLeft mouthUpperUpRight noseSneerLeft noseSneerRight tongueOut viseme_A viseme_E viseme_O viseme_U"


func test_seated_deform_rig() -> void:
	var path := "res://characters/sheep/sheep.tscn"
	check(ResourceLoader.exists(path), "missing production sheep scene")
	if failures:
		return
	var sheep := (load(path) as PackedScene).instantiate() as Node3D
	(Engine.get_main_loop() as SceneTree).root.add_child(sheep)
	var skeleton := sheep.find_children("*", "Skeleton3D", true, false)[0] as Skeleton3D
	check(skeleton.get_bone_count() <= 90, "bone budget")
	var required := "spine.01 spine.02 spine.03 spine.04 neck.01 neck.02 head jaw fleece.01 fleece.02".split(" ")
	for side: String in ["L", "R"]:
		for part: String in ["ear.%s.01", "ear.%s.02", "eye.%s", "lid.%s", "arm.%s", "forearm.%s", "hand.%s", "hoof_inner.%s", "hoof_outer.%s", "thigh.%s", "foot.%s"]:
			required.append(part % side)
	for bone in required:
		check(skeleton.find_bone("DEF-" + bone) >= 0, bone)
	var shapes := PackedStringArray()
	var triangles: Array[int] = [0, 0, 0]
	var height := 0.0
	for node in sheep.find_children("*", "MeshInstance3D", true, false):
		var item := node as MeshInstance3D
		var mesh := item.mesh as ArrayMesh
		var lod := 1 if item.name.ends_with("_LOD1") else (2 if item.name.ends_with("_LOD2") else 0)
		check(item.skin != null and item.get_node(item.skeleton) == skeleton, item.name)
		for index in mesh.get_surface_count():
			var arrays := mesh.surface_get_arrays(index)
			var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
			var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
			triangles[lod] += indices.size() / 3
			check(weights.size() == vertices.size() * 4, "four influences per vertex")
			for i in vertices.size():
				height = maxf(height, vertices[i].y)
				var total := 0.0
				for j in 4:
					total += weights[i * 4 + j]
				if absf(total - 1.0) > 0.0001:
					check(false, "%s vertex %d weight %f" % [item.name, i, total])
					break
		for i in mesh.get_blend_shape_count():
			shapes.append(mesh.get_blend_shape_name(i))
	check(height > 0.78 and height <= 0.86, "seat to crown")
	check(triangles[0] <= 60000 and triangles[0] > triangles[1] and triangles[1] > triangles[2] and triangles[2] > 0, str(triangles))
	check(shapes.size() == 56, "52 ARKit and four speech shapes")
	var face := skeleton.get_node("SK_Face") as MeshInstance3D
	for shape in SHAPES.split(" "):
		check(shapes.has(shape) and face.find_blend_shape_by_name(shape) >= 0, shape + " on the speaking face")
	sheep.free()
