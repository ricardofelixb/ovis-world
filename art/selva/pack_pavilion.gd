extends SceneTree

# After exporting assets/selva/pavilion.glb, run from the repository root:
#   tools/godot.sh --headless --path game --script ../art/selva/pack_pavilion.gd
# Packs the budgeted GLB interchange into a compressed runtime PackedScene with
# PBR finishes bound, lightmap_size_hint per part, and trimesh collision on solid meshes.
const OUTPUT := "res://worlds/selva/pavilion.scn"
const FINISHES := "res://decor/finishes/"
const MERIDIAN_BRASS := "res://worlds/meridian/brass.tres"

const TEXELS := {
	"Deck": 2048,
	"Runner": 640,
	"Pilings": 1792,
	"Columns": 896,
	"Balustrade": 896,
	"Screens": 512,
	"Library": 1024,
	"BoardFrame": 384,
	"RackConsole": 384,
	"LiftTotem": 256,
	"WaterBasin": 256,
	"Rugs": 640,
	"PlanterPots": 256,
	"RoofSoffit": 2048,
	"RoofShingles": 2048,
	"RoofTrusses": 1792,
	"Clerestory": 1792,
	"Lanterns": 384,
	"Salon": 384,
	"Books": 1152,
	"Bollards": 256,
}

const DYNAMIC_PARTS := ["Books"]
const COLLISION_PARTS := [
	"Deck",
	"Runner",
	"Columns",
	"Balustrade",
	"Screens",
	"Library",
	"BoardFrame",
	"RackConsole",
	"LiftTotem",
	"WaterBasin",
	"PlanterPots",
	"Salon",
	"Bollards",
]
const EMISSION := {"lamp": 3.8, "halo": 2.4, "silk": 1.65}


func _initialize() -> void:
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	var source := ProjectSettings.globalize_path("res://../assets/selva/pavilion.glb")
	var error := doc.append_from_file(source, state)
	if error != OK:
		push_error("pack_pavilion: failed to load %s (err %d)" % [source, error])
		quit(error)
		return

	var pavilion := doc.generate_scene(state)
	pavilion.name = "Pavilion"
	var materials: Dictionary[String, Material] = {}

	for part: MeshInstance3D in pavilion.find_children("*", "MeshInstance3D", true, false):
		var mesh := part.mesh as ArrayMesh
		var label := str(part.name).trim_prefix("SM_")
		part.name = label
		var size: int = TEXELS.get(label, 512)
		mesh.lightmap_size_hint = Vector2i.ONE * size
		part.gi_mode = (
			GeometryInstance3D.GI_MODE_DYNAMIC
			if label in DYNAMIC_PARTS
			else GeometryInstance3D.GI_MODE_STATIC
		)

		for surface in mesh.get_surface_count():
			var original := mesh.surface_get_material(surface) as StandardMaterial3D
			var key := original.resource_name if original else ""
			if label == "Deck" and key == "teak" and not ResourceLoader.exists(FINISHES + "teak.tres"):
				if "deck_teak" not in materials:
					var deck_oak := (load(FINISHES + "oak.tres") as ShaderMaterial).duplicate() as ShaderMaterial
					deck_oak.resource_name = "deck_teak"
					deck_oak.set_shader_parameter("tint", Color(0.60, 0.42, 0.28))
					materials["deck_teak"] = deck_oak
				mesh.surface_set_material(surface, materials["deck_teak"])
				continue
			if key not in materials:
				materials[key] = _finish(key, original)
			mesh.surface_set_material(surface, materials[key])

		part.owner = pavilion
		if label in COLLISION_PARTS:
			part.create_trimesh_collision()
			for child in part.find_children("*", "Node", true, false):
				child.owner = pavilion

	var out_dir := ProjectSettings.globalize_path("res://worlds/selva")
	DirAccess.make_dir_recursive_absolute(out_dir)

	var scene := PackedScene.new()
	error = scene.pack(pavilion)
	if error == OK:
		error = ResourceSaver.save(scene, OUTPUT, ResourceSaver.FLAG_COMPRESS)
	pavilion.free()
	quit(error)


func _finish(key: String, original: StandardMaterial3D) -> Material:
	# Bind scanned library finishes whenever present (including Track F when merged).
	var lib_path := FINISHES + key + ".tres"
	if key in ["oak", "felt", "travertine", "walnut", "concrete", "teak", "rattan", "jute_rug", "mossy_rock"]:
		if ResourceLoader.exists(lib_path):
			return load(lib_path) as Material

	if key == "brass":
		return load(MERIDIAN_BRASS) as Material

	# Graceful fallbacks for Track F finishes until assembly merges Track F.
	if key == "teak":
		var walnut := (load(FINISHES + "walnut.tres") as StandardMaterial3D).duplicate() as StandardMaterial3D
		walnut.resource_name = "teak"
		walnut.albedo_color = Color(0.92, 0.76, 0.60)
		walnut.roughness_texture = null
		walnut.roughness = 0.56
		return walnut

	if key == "rattan":
		var felt := (load(FINISHES + "felt.tres") as StandardMaterial3D).duplicate() as StandardMaterial3D
		felt.resource_name = "rattan"
		felt.albedo_texture = null
		felt.albedo_color = Color(0.62, 0.43, 0.24)
		felt.roughness = 0.74
		felt.rim_enabled = false
		felt.uv1_scale = Vector3(3.4, 3.4, 1.0)
		return felt

	if key == "jute_rug":
		var felt := (load(FINISHES + "felt.tres") as StandardMaterial3D).duplicate() as StandardMaterial3D
		felt.resource_name = "jute_rug"
		felt.albedo_texture = null
		felt.albedo_color = Color(0.66, 0.55, 0.40)
		felt.roughness = 0.90
		felt.rim = 0.14
		felt.uv1_scale = Vector3(2.8, 2.8, 1.0)
		return felt

	if key == "mossy_rock":
		var basalt := StandardMaterial3D.new()
		basalt.resource_name = "mossy_rock"
		basalt.albedo_texture = load(FINISHES + "concrete_color.res") as Texture2D
		basalt.albedo_color = Color(0.28, 0.295, 0.275)
		basalt.roughness_texture = basalt.albedo_texture
		basalt.roughness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_ALPHA
		basalt.roughness = 0.88
		basalt.normal_enabled = true
		basalt.normal_texture = load(FINISHES + "concrete_normal.res") as Texture2D
		basalt.normal_scale = 1.25
		basalt.uv1_scale = Vector3(0.75, 0.75, 1.0)
		basalt.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
		return basalt

	if key == "shingle":
		var shake := (load(FINISHES + "walnut.tres") as StandardMaterial3D).duplicate() as StandardMaterial3D
		shake.resource_name = "shingle"
		shake.albedo_color = Color(0.32, 0.25, 0.20)
		shake.roughness_texture = null
		shake.roughness = 0.84
		shake.uv1_scale = Vector3(0.8, 1.4, 1.0)
		return shake

	if key in EMISSION:
		original.emission_enabled = true
		original.emission = original.albedo_color
		original.emission_energy_multiplier = EMISSION[key]
		if key == "silk":
			original.roughness = 0.52
		return original

	if key == "water":
		original.albedo_color = Color(0.03, 0.075, 0.07)
		original.roughness = 0.05
		original.metallic = 0.12
		original.clearcoat_enabled = true
		original.clearcoat = 1.0
		original.clearcoat_roughness = 0.04
		return original

	if key == "ceramic":
		var clay := (load(FINISHES + "felt.tres") as StandardMaterial3D).duplicate() as StandardMaterial3D
		clay.resource_name = "ceramic"
		clay.albedo_texture = null
		clay.albedo_color = original.albedo_color
		clay.roughness = 0.76
		clay.normal_scale = 0.35
		clay.rim_enabled = false
		clay.uv1_scale = Vector3(1.8, 1.8, 1.0)
		return clay

	if key in ["rust", "sage", "linen", "cream", "wine"]:
		var felt := (load(FINISHES + "felt.tres") as StandardMaterial3D).duplicate() as StandardMaterial3D
		felt.resource_name = key
		felt.albedo_texture = null
		felt.albedo_color = original.albedo_color
		felt.rim_enabled = false
		return felt

	return original
