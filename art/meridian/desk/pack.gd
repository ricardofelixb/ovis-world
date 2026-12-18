# tools/godot.sh --headless --path game --script ../art/meridian/desk/pack.gd
# Keep the pipeline GLB outside res://. Store native meshes so fresh checkouts
# and exported games don't need an editor import or runtime glTF parser.
extends SceneTree

const OUTPUT := "res://worlds/meridian/desk/folio.scn"
const LIGHTMAP_SIZES := {
	"SM_Joinery": 1152, "SM_Display": 384, "SM_Stationery": 576,
	"SM_Guest": 288, "SM_Mascot": 288, "SM_Keys": 196, "SM_Stem": 148,
	"SM_Pivot": 96, "SM_Plate": 172,
}


func _initialize() -> void:
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	var err := doc.append_from_file("../assets/meridian/desk/folio.glb", state)
	if err != OK:
		quit(err)
		return
	var model := doc.generate_scene(state)
	for part: MeshInstance3D in model.get_children():
		var piece := String(part.name).get_slice("_LOD", 0)
		_configure_lod(part, piece)
		for i in part.mesh.get_surface_count():
			_finish_surface(part, i, piece)
	var scene := PackedScene.new()
	err = scene.pack(model)
	model.free()
	quit(ResourceSaver.save(scene, OUTPUT, ResourceSaver.FLAG_COMPRESS) if err == OK else err)


func _configure_lod(part: MeshInstance3D, piece: String) -> void:
	var lod := 0 if piece == part.name else int(String(part.name).right(1))
	part.visibility_range_begin = [0.0, 3.5, 8.0][lod]
	part.visibility_range_end = [3.5, 8.0, 0.0][lod]
	# Don't bake duplicate silhouettes or shadows for the three moving parts.
	if lod == 0 and piece in LIGHTMAP_SIZES:
		var size: int = LIGHTMAP_SIZES[piece]
		(part.mesh as ArrayMesh).lightmap_size_hint = Vector2i.ONE * size
		part.gi_mode = GeometryInstance3D.GI_MODE_STATIC
	else:
		part.gi_mode = GeometryInstance3D.GI_MODE_DYNAMIC


func _finish_surface(part: MeshInstance3D, i: int, piece: String) -> void:
	var mat := part.mesh.surface_get_material(i) as StandardMaterial3D
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	for texture: ImageTexture in [mat.albedo_texture, mat.normal_texture]:
		if texture and not texture.get_image().has_mipmaps():
			var image := texture.get_image()
			image.generate_mipmaps(texture == mat.normal_texture)
			texture.set_image(image)
	if mat.resource_name == "Walnut":
		part.set_surface_override_material(i, preload("res://decor/finishes/walnut.tres"))
	elif mat.resource_name == "Signal" and piece == "SM_Plate":
		part.set_surface_override_material(i, _cue_material(mat, false))
	elif mat.resource_name == "Silk" and piece == "SM_Shade":
		part.set_surface_override_material(i, _cue_material(mat, true))


func _cue_material(source: StandardMaterial3D, shade: bool) -> StandardMaterial3D:
	var mat := source.duplicate() as StandardMaterial3D
	mat.resource_local_to_scene = true
	mat.emission_enabled = true
	mat.emission = Color("ffbe73") if shade else Color("ff932d")
	if shade:
		mat.emission_texture = mat.albedo_texture
		mat.emission_energy_multiplier = 0.46
		mat.albedo_color = Color("ab8457")
	return mat
