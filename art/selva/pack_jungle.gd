extends SceneTree

# Run from the repository root after exporting assets/selva/jungle_kit.glb:
#   tools/godot.sh --headless --path game --script ../art/selva/pack_jungle.gd
# Keeps the GLB as the budgeted pipeline interchange while packing a compressed
# runtime PackedScene with clean material names and JUNGLE_LAYER assignment.

const OUTPUT := "res://decor/jungle/jungle_kit.scn"
const JUNGLE_LAYER := 1 << 5
const DOUBLE_SIDED := ["leaf_broad", "leaf_palm", "leaf_fern", "vine"]
const STATIC_ROCKS := ["CliffMain", "CliffButtress", "WaterfallLedgeA", "WaterfallLedgeB", "BoulderA", "BoulderB", "RiverStone"]

const FALLBACKS := {
	"mossy_rock": {"color": Color("2a2d28"), "roughness": 0.84, "specular": 0.38},
	"jungle_ground": {"color": Color("2d261b"), "roughness": 0.90, "specular": 0.30},
	"bark": {"color": Color("3b2f24"), "roughness": 0.88, "specular": 0.32},
	"leaf_broad": {"color": Color("2a5920"), "roughness": 0.42, "specular": 0.48},
	"leaf_palm": {"color": Color("306324"), "roughness": 0.44, "specular": 0.46},
	"leaf_fern": {"color": Color("3a7026"), "roughness": 0.48, "specular": 0.42},
	"bamboo": {"color": Color("556e2d"), "roughness": 0.34, "specular": 0.52},
	"vine": {"color": Color("27521d"), "roughness": 0.46, "specular": 0.44},
}


func _initialize() -> void:
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	var source := ProjectSettings.globalize_path("res://../assets/selva/jungle_kit.glb")
	var error := doc.append_from_file(source, state)
	if error != OK:
		printerr("Failed to read ", source, " error=", error)
		quit(error)
		return

	var generated := doc.generate_scene(state)
	var kit := Node3D.new()
	kit.name = "JungleKit"

	var materials: Dictionary[String, StandardMaterial3D] = {}
	var parts := generated.find_children("*", "MeshInstance3D", true, false)
	parts.sort_custom(func(a: Node, b: Node) -> bool: return str(a.name) < str(b.name))

	for node: Node in parts:
		var part := node as MeshInstance3D
		var mesh := part.mesh as ArrayMesh
		if mesh == null:
			continue
		var label := str(part.name).trim_prefix("SM_")
		var clean := MeshInstance3D.new()
		clean.name = label
		clean.mesh = mesh.duplicate() as ArrayMesh
		clean.transform = Transform3D.IDENTITY
		clean.layers = JUNGLE_LAYER
		clean.gi_mode = GeometryInstance3D.GI_MODE_STATIC if label in STATIC_ROCKS else GeometryInstance3D.GI_MODE_DYNAMIC
		for surface: int in clean.mesh.get_surface_count():
			var original := clean.mesh.surface_get_material(surface) as StandardMaterial3D
			var key := original.resource_name if original != null else "mossy_rock"
			if key not in materials:
				materials[key] = _make_material(key, original)
			clean.mesh.surface_set_material(surface, materials[key])
		kit.add_child(clean)
		clean.owner = kit

	generated.free()

	var out_dir := ProjectSettings.globalize_path(OUTPUT.get_base_dir())
	DirAccess.make_dir_recursive_absolute(out_dir)

	var scene := PackedScene.new()
	error = scene.pack(kit)
	if error == OK:
		error = ResourceSaver.save(scene, OUTPUT, ResourceSaver.FLAG_COMPRESS)
	kit.free()
	if error == OK:
		print("Packed ", OUTPUT, " with ", parts.size(), " meshes and ", materials.size(), " materials.")
	else:
		printerr("Failed to pack ", OUTPUT, " error=", error)
	quit(error)


func _make_material(key: String, original: StandardMaterial3D) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.resource_name = key
	if FALLBACKS.has(key):
		var spec: Dictionary = FALLBACKS[key]
		var col: Color = spec["color"]
		var rough: float = spec["roughness"]
		var spec_val: float = spec["specular"]
		mat.albedo_color = col
		mat.roughness = rough
		mat.metallic_specular = spec_val
	elif original != null:
		mat.albedo_color = original.albedo_color
		mat.roughness = original.roughness
	mat.metallic = 0.0
	if key in DOUBLE_SIDED:
		mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	return mat
