extends SceneTree

# Run from the repository root after exporting assets/costa/coastal_kit.glb:
#   tools/godot.sh --headless --path game --script ../art/costa/pack_coastal.gd
# Keeps the GLB as the budgeted pipeline interchange while packing a compressed
# runtime PackedScene with clean material names and COASTAL_LAYER assignment.

const OUTPUT := "res://decor/coastal/coastal_kit.scn"
const COASTAL_LAYER := 1 << 5
const DOUBLE_SIDED := [
	"cypress_foliage",
	"stone_pine_foliage",
	"olive_foliage",
	"indoor_olive_foliage",
	"bougainvillea_leaf",
	"bougainvillea_blossom",
]
const STATIC_ROCKS := [
	"KarstCliffOutcrop",
	"LimestoneSeaStack",
	"LimestoneBoulderA",
	"TerraceWallRock",
	"DryStoneWall",
]

const FALLBACKS := {
	"cliff_limestone": {"color": Color("c7bca8"), "roughness": 0.84, "specular": 0.34, "metallic": 0.0},
	"bark": {"color": Color("544538"), "roughness": 0.90, "specular": 0.28, "metallic": 0.0},
	"pine_bark": {"color": Color("6e4a35"), "roughness": 0.86, "specular": 0.30, "metallic": 0.0},
	"cypress_foliage": {"color": Color("1a321d"), "roughness": 0.62, "specular": 0.32, "metallic": 0.0},
	"stone_pine_foliage": {"color": Color("254020"), "roughness": 0.58, "specular": 0.34, "metallic": 0.0},
	"olive_foliage": {"color": Color("55674a"), "roughness": 0.56, "specular": 0.36, "metallic": 0.0},
	"indoor_olive_foliage": {"color": Color("5c7050"), "roughness": 0.50, "specular": 0.38, "metallic": 0.0},
	"bougainvillea_leaf": {"color": Color("1c3a16"), "roughness": 0.48, "specular": 0.38, "metallic": 0.0},
	"bougainvillea_blossom": {"color": Color("c61c5b"), "roughness": 0.54, "specular": 0.30, "metallic": 0.0},
	"yacht_hull_white": {"color": Color("f6f4ef"), "roughness": 0.10, "specular": 0.76, "metallic": 0.0},
	"yacht_hull_dark": {"color": Color("16202c"), "roughness": 0.18, "specular": 0.58, "metallic": 0.08},
	"yacht_teak": {"color": Color("966a41"), "roughness": 0.62, "specular": 0.34, "metallic": 0.0},
	"yacht_cushion": {"color": Color("ebe5d7"), "roughness": 0.76, "specular": 0.22, "metallic": 0.0},
	"yacht_glass": {"color": Color("0b151e"), "roughness": 0.05, "specular": 0.76, "metallic": 0.10},
	"yacht_chrome": {"color": Color("d3dae1"), "roughness": 0.16, "specular": 0.78, "metallic": 0.92},
	"sail_canvas": {"color": Color("ede9de"), "roughness": 0.72, "specular": 0.28, "metallic": 0.0},
}


func _initialize() -> void:
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	var source := ProjectSettings.globalize_path("res://../assets/costa/coastal_kit.glb")
	var error := doc.append_from_file(source, state)
	if error != OK:
		printerr("Failed to read ", source, " error=", error)
		quit(error)
		return

	var generated := doc.generate_scene(state)
	var kit := Node3D.new()
	kit.name = "CoastalKit"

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
		clean.layers = COASTAL_LAYER
		clean.gi_mode = GeometryInstance3D.GI_MODE_STATIC if label in STATIC_ROCKS else GeometryInstance3D.GI_MODE_DYNAMIC
		for surface: int in clean.mesh.get_surface_count():
			var original := clean.mesh.surface_get_material(surface) as StandardMaterial3D
			var key := original.resource_name if original != null else "cliff_limestone"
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
		var metal_val: float = spec["metallic"]
		mat.albedo_color = col
		mat.roughness = rough
		mat.metallic_specular = spec_val
		mat.metallic = metal_val
	elif original != null:
		mat.albedo_color = original.albedo_color
		mat.roughness = original.roughness
		mat.metallic = original.metallic
	if key in DOUBLE_SIDED:
		mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	return mat
