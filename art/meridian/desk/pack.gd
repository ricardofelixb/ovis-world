# tools/godot.sh --headless --path game --script ../art/meridian/desk/pack.gd
# Keep the pipeline GLB outside res://. Store native meshes so fresh checkouts
# and exported games don't need an editor import or runtime glTF parser.
extends SceneTree

const OUTPUT := "res://worlds/meridian/desk/folio.scn"


func _initialize() -> void:
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	var err := doc.append_from_file("../assets/meridian/desk/folio.glb", state)
	if err != OK:
		quit(err)
		return
	var model := doc.generate_scene(state)
	var texels := {"SM_Joinery": 1152, "SM_Display": 384, "SM_Stationery": 576,
		"SM_Guest": 288, "SM_Mascot": 288, "SM_Keys": 196, "SM_Stem": 148,
		"SM_Pivot": 96, "SM_Plate": 172}
	for child in model.get_children():
		var part := child as MeshInstance3D
		var piece := String(part.name).trim_suffix("_LOD1").trim_suffix("_LOD2")
		var lod := 0 if piece == part.name else int(String(part.name).right(1))
		part.visibility_range_begin = [0.0, 3.5, 8.0][lod]
		part.visibility_range_end = [3.5, 8.0, 0.0][lod]
		if lod == 0 and piece in texels:
			var size: int = texels[piece]
			(part.mesh as ArrayMesh).lightmap_size_hint = Vector2i.ONE * size
			part.gi_mode = GeometryInstance3D.GI_MODE_STATIC
		else:
			part.gi_mode = GeometryInstance3D.GI_MODE_DYNAMIC
		for i in part.mesh.get_surface_count():
			var mat := part.mesh.surface_get_material(i) as StandardMaterial3D
			mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
			for texture: ImageTexture in [mat.albedo_texture, mat.normal_texture]:
				if texture and not texture.get_image().has_mipmaps():
					var image := texture.get_image()
					image.generate_mipmaps(texture == mat.normal_texture)
					texture.set_image(image)
			if mat.resource_name == "Signal" and piece == "SM_Plate":
				var dot := mat.duplicate() as StandardMaterial3D
				dot.resource_local_to_scene = true
				dot.emission_enabled = true
				dot.emission = Color("ff932d")
				part.set_surface_override_material(i, dot)
			elif mat.resource_name == "Walnut":
				part.set_surface_override_material(i, preload("res://decor/finishes/walnut.tres"))
			elif mat.resource_name == "Silk" and piece == "SM_Shade":
				var shade := mat.duplicate() as StandardMaterial3D
				shade.emission_enabled = true
				shade.emission = Color("ffbe73")
				shade.emission_texture = shade.albedo_texture
				shade.emission_energy_multiplier = 0.46
				shade.albedo_color = Color("ab8457")
				shade.resource_local_to_scene = true
				part.set_surface_override_material(i, shade)
	var scene := PackedScene.new()
	err = scene.pack(model)
	model.free()
	quit(ResourceSaver.save(scene, OUTPUT, ResourceSaver.FLAG_COMPRESS) if err == OK else err)
