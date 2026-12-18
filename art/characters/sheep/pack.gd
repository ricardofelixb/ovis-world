extends SceneTree

# After tools/export-all.sh --write, run from the root:
# tools/godot.sh --headless --path game --script ../art/characters/sheep/pack.gd
# Keep a single ready-to-instance scene, no editor import cache or runtime GLB parse.
const ROOT := "res://characters/sheep/"


func painted(shader: Shader) -> ShaderMaterial:
	var material := ShaderMaterial.new()
	material.shader = shader
	return material


func _initialize() -> void:
	var gltf := GLTFDocument.new()
	var state := GLTFState.new()
	var source := ProjectSettings.globalize_path("res://../assets/characters/sheep/sheep.glb")
	if gltf.append_from_file(source, state) != OK:
		quit(1)
		return
	var sheep := gltf.generate_scene(state)
	var rig := sheep.get_node("SheepRig/Skeleton3D") as Skeleton3D
	var coat := rig.get_node("SK_Fleece") as MeshInstance3D
	var wool := coat.mesh.surface_get_material(0) as BaseMaterial3D
	var fleece := painted(preload(ROOT + "fleece.gdshader"))
	var trim := painted(preload(ROOT + "tailoring.gdshader"))
	var eye := painted(preload(ROOT + "eye.gdshader"))
	for texture: Texture2D in state.get_images():
		var image := texture.get_image()
		image.generate_mipmaps(texture == wool.normal_texture)
		(texture as ImageTexture).set_image(image)
	fleece.set_shader_parameter("yarn", wool.albedo_texture)
	fleece.set_shader_parameter("loops", wool.normal_texture)
	fleece.set_shader_parameter("orm", wool.ao_texture)
	trim.set_shader_parameter("grain", wool.normal_texture)
	for child in rig.get_children():
		var part := child as MeshInstance3D
		if part.name.begins_with("SK_Eye"):
			part.mesh.surface_set_material(0, eye)
			continue
		part.mesh.surface_set_material(0, fleece if part.name.begins_with("SK_Fleece") else trim)
		# Keep the face and gaze live at every distance. Switch the two outer layers together.
		if part.name == &"SK_Face":
			continue
		part.custom_aabb = AABB(Vector3(-0.45, -0.05, -0.4), Vector3(0.9, 1, 0.9))
		if part.name.ends_with("_LOD2"):
			part.visibility_range_begin = 7.0
		elif part.name.ends_with("_LOD1"):
			part.visibility_range_begin = 3.0
			part.visibility_range_end = 7.0
		else:
			part.visibility_range_end = 3.0
	for side: String in ["L", "R"]:
		var look := LookAtModifier3D.new()
		look.name = "Look" + side
		rig.add_child(look)
		look.owner = sheep
		look.bone_name = "DEF-eye." + side
		look.forward_axis = SkeletonModifier3D.BONE_AXIS_PLUS_Z
		look.target_node = ^"../../../../Gaze"
	var packed := PackedScene.new()
	var result := packed.pack(sheep)
	if result == OK:
		result = ResourceSaver.save(packed, ROOT + "rig.scn", ResourceSaver.FLAG_COMPRESS)
	sheep.free()
	quit(result)
