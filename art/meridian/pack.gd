extends SceneTree

# After tools/export-all.sh --write, from the repository root:
# godot --headless --path game --script ../art/meridian/pack.gd
# Repack before rebaking NightGI. Keep the GLB as the budgeted pipeline interchange;
# the runtime scene binds the finish library without relying on an editor import cache.
const OUTPUT := "res://worlds/meridian/studio.scn"
const TEXELS := {
	"Parquet": 1536, "Coffers": 1024, "Rear": 768, "Cab": 512, "Beams": 768,
	"Curtainwall": 768, "Oculus": 768, "Armillary": 512, "Library": 768,
	"Board": 512, "Niche": 768, "Rugs": 512, "Salon": 512, "Drives": 512,
}
const MOVABLE := ["PortDoor", "StarboardDoor", "Books", "Pillows", "Sofa"]
const DETAIL := ["Panorama", "Pause", "Transit", "Dial", "Bulbs", "Type", "Reveals"]
const OUTPUT_DIR := "res://worlds/meridian/"
const FINISHES := "res://decor/finishes/"
const EMISSION := {"lamp": 4.0, "halo": 2.8, "led": 2.0}


func _initialize() -> void:
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	var source := ProjectSettings.globalize_path("res://../assets/meridian/studio.glb")
	var error := doc.append_from_file(source, state)
	if error != OK:
		quit(error)
		return
	var studio := doc.generate_scene(state)
	studio.name = "Studio"
	var materials: Dictionary[String, Material] = {}
	for part: MeshInstance3D in studio.find_children("*", "MeshInstance3D", true, false):
		var mesh := part.mesh as ArrayMesh
		var label := str(part.name).trim_prefix("SM_")
		part.name = label
		mesh = preload("wings.gd").expand(mesh, label)
		part.mesh = mesh
		var size: int = TEXELS.get(label, 384)
		mesh.lightmap_size_hint = Vector2i.ONE * size
		part.gi_mode = GeometryInstance3D.GI_MODE_STATIC
		if label in MOVABLE or label in DETAIL:
			part.gi_mode = GeometryInstance3D.GI_MODE_DYNAMIC
		if label in ["Panorama", "Transit", "Bulbs"]:
			part.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		for surface in mesh.get_surface_count():
			var original := mesh.surface_get_material(surface) as StandardMaterial3D
			var key := original.resource_name
			if key not in materials:
				materials[key] = _finish(key, original)
			var finish := materials[key]
			if label == "Library" and key == "walnut":
				var wood := finish as StandardMaterial3D
				var boards := ShaderMaterial.new()
				boards.shader = preload("res://decor/furniture/joinery.gdshader")
				boards.set_shader_parameter("walnut", wood.albedo_texture)
				boards.set_shader_parameter("pores", wood.normal_texture)
				finish = boards
			elif label == "Library" and key == "halo":
				var diffuser := finish.duplicate() as StandardMaterial3D
				diffuser.albedo_color = Color("9c6536")
				diffuser.emission = Color("ce8542")
				finish = diffuser
			mesh.surface_set_material(surface, finish)
		part.owner = studio
		if label in ["Parquet", "Panorama", "Rear", "Cab", "Pause", "Board", "Niche",
				"Drives", "Library", "Sofa", "Salon"]:
			part.create_trimesh_collision()
			for child in part.find_children("*", "Node", true, false):
				child.owner = studio
	# Dress the render meshes only after capturing the original collision shells.
	preload("../furniture/bindery.gd").new().build(studio, materials)
	preload("../furniture/upholstery.gd").new().build(studio)
	preload("partitions.gd").new().build(studio)
	preload("balcony.gd").new().build(studio)
	var scene := PackedScene.new()
	error = scene.pack(studio)
	if error == OK:
		error = ResourceSaver.save(scene, OUTPUT, ResourceSaver.FLAG_COMPRESS)
	studio.free()
	quit(error)


func _finish(key: String, original: StandardMaterial3D) -> Material:
	if key in ["oak", "felt", "travertine", "walnut", "concrete"]:
		return load(FINISHES + key + ".tres") as Material
	if key in ["brass", "glass", "rug"]:
		return load(OUTPUT_DIR + key + ".tres") as Material
	if key in EMISSION:
		original.emission_enabled = true
		original.emission = original.albedo_color
		original.emission_energy_multiplier = EMISSION[key]
	elif key == "smoke":
		original.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		original.albedo_color = Color(0.12, 0.16, 0.19, 0.83)
		original.roughness = 0.17
	elif key in ["rust", "jade", "linen", "cream", "sage", "wine"]:
		var felt := load(FINISHES + "felt.tres") as StandardMaterial3D
		var textile := felt.duplicate() as StandardMaterial3D
		textile.albedo_texture = null
		textile.albedo_color = original.albedo_color
		textile.resource_name = key
		return textile
	return original
