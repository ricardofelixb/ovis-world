extends SceneTree

# Run from the repository root after exporting assets/vinter/alpine_kit.glb:
#   tools/godot.sh --headless --path game --script ../art/vinter/pack_alpine.gd
# Keeps the GLB as the budgeted pipeline interchange while packing a compressed
# runtime PackedScene with clean material names and ALPINE_LAYER assignment.

const OUTPUT := "res://decor/alpine/alpine_kit.scn"
const ALPINE_LAYER := 1 << 5
const DOUBLE_SIDED := ["pine_needles", "juniper_needles", "indoor_needles", "frost_twigs"]
const STATIC_ROCKS := ["GraniteBoulderA", "GraniteBoulderB", "AlpineCliffOutcrop"]

const FALLBACKS := {
	"alpine_stone": {"color": Color("4a4f57"), "roughness": 0.86, "specular": 0.36},
	"fresh_snow": {"color": Color("e6ecf5"), "roughness": 0.64, "specular": 0.42},
	"bark": {"color": Color("382b22"), "roughness": 0.90, "specular": 0.28},
	"birch_bark": {"color": Color("d9d6cf"), "roughness": 0.78, "specular": 0.34},
	"pine_needles": {"color": Color("1a3620"), "roughness": 0.56, "specular": 0.38},
	"juniper_needles": {"color": Color("244233"), "roughness": 0.58, "specular": 0.36},
	"frost_twigs": {"color": Color("696460"), "roughness": 0.72, "specular": 0.34},
	"indoor_needles": {"color": Color("244a27"), "roughness": 0.48, "specular": 0.40},
}


func _initialize() -> void:
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	var source := ProjectSettings.globalize_path("res://../assets/vinter/alpine_kit.glb")
	var error := doc.append_from_file(source, state)
	if error != OK:
		printerr("Failed to read ", source, " error=", error)
		quit(error)
		return

	var generated := doc.generate_scene(state)
	var kit := Node3D.new()
	kit.name = "AlpineKit"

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
		clean.layers = ALPINE_LAYER
		clean.gi_mode = GeometryInstance3D.GI_MODE_STATIC if label in STATIC_ROCKS else GeometryInstance3D.GI_MODE_DYNAMIC
		for surface: int in clean.mesh.get_surface_count():
			var original := clean.mesh.surface_get_material(surface) as StandardMaterial3D
			var key := original.resource_name if original != null else "alpine_stone"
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
