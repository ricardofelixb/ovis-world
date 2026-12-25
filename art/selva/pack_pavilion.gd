extends SceneTree

# After exporting assets/selva/pavilion.glb, run from the repository root:
#   tools/godot.sh --headless --path game --script ../art/selva/pack_pavilion.gd
# Packs the budgeted GLB interchange into a compressed runtime PackedScene with
# PBR finishes bound, shared studio-grade bookcases/books/pottery/twill cushions
# mounted onto Selva's open-frame teak lounge furniture, lightmap_size_hint per
# part, and trimesh collision on solid meshes.
const Bookcase = preload("../furniture/bookcase.gd")
const Bindery = preload("../furniture/bindery.gd")
const Upholstery = preload("../furniture/upholstery.gd")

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
	"Salon": 768,
	"Bollards": 256,
}

const COLLISION_PARTS := [
	"Deck",
	"Runner",
	"Columns",
	"Balustrade",
	"Screens",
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
		part.gi_mode = GeometryInstance3D.GI_MODE_STATIC

		for surface in mesh.get_surface_count():
			var original := mesh.surface_get_material(surface) as StandardMaterial3D
			var key := original.resource_name if original else ""
			if key not in materials:
				materials[key] = _finish(key, original)
			mesh.surface_set_material(surface, materials[key])

		part.owner = pavilion
		if label in COLLISION_PARTS:
			part.create_trimesh_collision()
			for child in part.find_children("*", "Node", true, false):
				child.owner = pavilion

	_mount_furniture(pavilion, materials)

	var out_dir := ProjectSettings.globalize_path("res://worlds/selva")
	DirAccess.make_dir_recursive_absolute(out_dir)

	var scene := PackedScene.new()
	error = scene.pack(pavilion)
	if error == OK:
		error = ResourceSaver.save(scene, OUTPUT, ResourceSaver.FLAG_COMPRESS)
	pavilion.free()
	quit(error)


func _mount_furniture(pavilion: Node, materials: Dictionary[String, Material]) -> void:
	var walnut := load(FINISHES + "walnut.tres") as StandardMaterial3D
	var travertine := load(FINISHES + "travertine.tres") as Material
	var brass := load(MERIDIAN_BRASS) as Material
	var furniture_mats := _furniture_materials(materials, walnut, travertine, brass)

	# 1) Architectural modular bookcases clearing roof_soffit_y and truss tie beams (3.74m < 3.95m),
	# strictly inside floor.gd BLOCKS & OPAQUE_PARTITIONS footprints.
	var bookcase_specs: Array[Dictionary] = [
		# Twin Far West Bamboo Study Wall bookcases flanking (-29.0, 0.0) gable column
		{
			"x": -28.88, "z": -2.42, "yaw": PI * 0.5, "bays": 5, "rows": 6, "double_sided": false,
			"layouts": [[".V...", "..sV.", "V...V", ".sVs.", "...V.", "sV.s."]],
		},
		{
			"x": -28.88, "z": 2.42, "yaw": PI * 0.5, "bays": 5, "rows": 6, "double_sided": false,
			"layouts": [["...V.", "s..Vs", "V...V", ".sV.s", ".V...", "sVs.."]],
		},
		# South Salon Feature Bookcase inside BLOCKS Rect2(-18.5, 5.5, 6.0, 0.75)
		{
			"x": -15.50, "z": 5.94, "yaw": PI, "bays": 6, "rows": 6, "double_sided": false,
			"layouts": [[".V....", "..sV.s", "V....V", ".sVs..", "....V.", "sV.s.s"]],
		},
		# Double-sided Library Divider inside OPAQUE_PARTITIONS Rect2(-19.1, -2.1, 1.0, 3.6)
		{
			"x": -18.60, "z": -0.30, "yaw": PI * 0.5, "bays": 4, "rows": 6,
			"double_sided": true, "shelf_depth": 0.37,
			"layouts": [
				[".V..", "s.V.", "...V", ".sV.", "V...", "s.Vs"],
				["..V.", ".Vs.", "V...", "..Vs", "..V.", "sV.s"],
			],
		},
	]
	var lib_info := Bookcase.build_mounted(
		pavilion,
		bookcase_specs,
		walnut,
		travertine,
		brass,
		Bookcase.halo_material(2.4),
		furniture_mats["bronze"],
		Color(0.95, 0.90, 0.86),
		TEXELS["Library"]
	)

	# 2) 48-edition hardcover books, leaning stacks, extracted Meridian turned ceramic vases,
	# plus curated art-book stacks & ceramic vases resting flush on Selva's fluted teak coffee tables.
	var meridian_books := Bindery.load_meridian_books_mesh()
	var raw_shelves: Array = lib_info["shelves"]
	var shelves: Array[Dictionary] = []
	shelves.assign(raw_shelves)
	var tabletop_vignettes: Array[Dictionary] = [
		{
			"pos": Vector3(-15.50, 0.390, -0.35),
			"yaw": 0.25,
			"books": 3,
			"book_offset": Vector3(-0.15, 0.0, 0.09),
			"vase_offset": Vector3(0.20, 0.0, -0.10),
			"vase_index": 0,
		},
		{
			"pos": Vector3(14.05, 0.380, -1.85),
			"yaw": -0.32,
			"books": 2,
			"book_offset": Vector3(-0.12, 0.0, -0.07),
			"vase_offset": Vector3(0.16, 0.0, 0.09),
			"vase_index": 5,
		},
	]
	Bindery.new().build_mounted(
		pavilion,
		shelves,
		furniture_mats,
		meridian_books,
		null,
		[],
		5147,
		tabletop_vignettes
	)

	# 3) Puffed basket-twill seat/back cushions + pinched throw pillows fitted flush inside
	# Selva's open-frame Danish/Bali teak lounge chairs and 2-seat settee (SM_Salon).
	var cushion_placements: Array[Dictionary] = [
		# Bamboo Study Reading Salon (matches build_pavilion.py build_salon coordinates exactly)
		{"x": -15.50, "z": 1.62, "yaw": PI, "seats": 2, "dye": "53776b", "throws": ["de7447", "eee3ca"]},
		{"x": -17.05, "z": -0.35, "yaw": PI * 0.5, "seats": 1, "dye": "ead7b7", "throws": ["da7342"]},
		{"x": -13.85, "z": -0.35, "yaw": -PI * 0.5, "seats": 1, "dye": "da7342", "throws": ["a8baa4"]},
		{"x": -15.50, "z": -2.02, "yaw": 0.16, "seats": 1, "dye": "ead7b7", "throws": ["53776b"]},
		# East River Hall Lounge Nook
		{"x": 15.22, "z": -3.15, "yaw": -1.05, "seats": 1, "dye": "da7342", "throws": ["b5c4ad"]},
		{"x": 15.22, "z": -0.60, "yaw": -2.10, "seats": 1, "dye": "53776b", "throws": ["ed8650"]},
	]
	Upholstery.new().build_open_frame_cushions(pavilion, cushion_placements)


func _furniture_materials(
	existing: Dictionary[String, Material],
	walnut: Material,
	travertine: Material,
	brass: Material
) -> Dictionary[String, Material]:
	var mats: Dictionary[String, Material] = {}
	for key: String in existing:
		mats[key] = existing[key]
	mats["walnut"] = walnut
	mats["travertine"] = travertine
	mats["brass"] = brass
	mats["bronze"] = Bookcase.bronze_material()

	# Warm ceramic glazes for Meridian's turned pottery vases.
	var glaze_colors := {
		"ink": Color("1f2529"),
		"paper": Color("dfd4c0"),
		"wine": Color("6b2c25"),
		"sage": Color("475d52"),
	}
	var felt := load(FINISHES + "felt.tres") as StandardMaterial3D
	for key: String in glaze_colors:
		var mat := felt.duplicate() as StandardMaterial3D
		mat.resource_name = key
		mat.albedo_texture = null
		mat.albedo_color = glaze_colors[key]
		mat.roughness = 0.62 if key in ["ink", "wine"] else 0.72
		mat.rim_enabled = false
		mats[key] = mat

	return mats


func _finish(key: String, original: StandardMaterial3D) -> Material:
	var lib_path := FINISHES + key + ".tres"
	if key in ["oak", "felt", "travertine", "walnut", "concrete", "teak", "rattan", "jute_rug", "mossy_rock"]:
		if ResourceLoader.exists(lib_path):
			return load(lib_path) as Material

	if key == "brass":
		return load(MERIDIAN_BRASS) as Material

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

	return original
