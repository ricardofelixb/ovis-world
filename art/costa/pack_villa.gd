extends SceneTree

# After exporting assets/costa/villa.glb, run from the repository root:
#   tools/godot.sh --headless --path game --script ../art/costa/pack_villa.gd
# Packs the budgeted GLB interchange into a compressed runtime PackedScene with
# Mediterranean cliffside PBR finishes bound, shared walnut bookcases/48-edition
# books/pottery/twill coastal cushions mounted onto Costa's honey-cedar lounge
# frames, lightmap_size_hint per part, and trimesh collision on solid meshes.
const Bookcase = preload("../furniture/bookcase.gd")
const Bindery = preload("../furniture/bindery.gd")
const Upholstery = preload("../furniture/upholstery.gd")

const OUTPUT := "res://worlds/costa/villa.scn"
const FINISHES := "res://decor/finishes/"
const MERIDIAN_BRASS := "res://worlds/meridian/brass.tres"

const TEXELS := {
	"Floor": 1536,
	"Runner": 512,
	"Terrace": 1792,
	"InfinityWater": 640,
	"Foundation": 2048,
	"Columns": 1536,
	"Mullions": 1152,
	"Glazing": 1152,
	"Walls": 1152,
	"Screens": 512,
	"Hearth": 1024,
	"RoofSoffit": 2048,
	"RoofTrusses": 2048,
	"RoofOuter": 2048,
	"Lanterns": 512,
	"BoardFrame": 384,
	"RackConsole": 384,
	"LiftTotem": 256,
	"SettingsTotem": 256,
	"Rugs": 640,
	"PlanterPots": 512,
	"Salon": 1024,
	"Library": 1024,
}

const COLLISION_PARTS := [
	"Floor",
	"Runner",
	"Terrace",
	"Columns",
	"Walls",
	"Screens",
	"Hearth",
	"Glazing",
	"SliderWest",
	"SliderEast",
	"Mullions",
	"BoardFrame",
	"RackConsole",
	"LiftTotem",
	"SettingsTotem",
	"PlanterPots",
	"Salon",
]

const EMISSION := {
	"ember": 2.2,
	"alabaster_glass": 1.65,
	"halo": 1.85,
}


func _initialize() -> void:
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	var source := ProjectSettings.globalize_path("res://../assets/costa/villa.glb")
	var error := doc.append_from_file(source, state)
	if error != OK:
		push_error("pack_villa: failed to load %s (err %d)" % [source, error])
		quit(error)
		return

	var villa := doc.generate_scene(state)
	villa.name = "Villa"
	var materials: Dictionary[String, Material] = {}

	for part: MeshInstance3D in villa.find_children("*", "MeshInstance3D", true, false):
		var mesh := part.mesh as ArrayMesh
		var label := str(part.name).trim_prefix("SM_")
		part.name = label
		var size: int = TEXELS.get(label, 512)
		mesh.lightmap_size_hint = Vector2i.ONE * size
		var sliding := label in ["SliderWest", "SliderEast"]
		part.gi_mode = GeometryInstance3D.GI_MODE_DYNAMIC if sliding else GeometryInstance3D.GI_MODE_STATIC
		if sliding or label in ["Glazing", "InfinityWater"]:
			part.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

		for surface in mesh.get_surface_count():
			var original := mesh.surface_get_material(surface) as StandardMaterial3D
			var key := original.resource_name if original else ""
			if key not in materials:
				materials[key] = _finish(key, original)
			mesh.surface_set_material(surface, materials[key])

		part.owner = villa
		if label in COLLISION_PARTS:
			part.create_trimesh_collision()
			for child in part.find_children("*", "Node", true, false):
				child.owner = villa

	_mount_furniture(villa, materials)

	var out_dir := ProjectSettings.globalize_path("res://worlds/costa")
	DirAccess.make_dir_recursive_absolute(out_dir)

	var scene := PackedScene.new()
	error = scene.pack(villa)
	if error == OK:
		error = ResourceSaver.save(scene, OUTPUT, ResourceSaver.FLAG_COMPRESS)
	villa.free()
	quit(error)


func _mount_furniture(villa: Node, materials: Dictionary[String, Material]) -> void:
	var walnut := load(FINISHES + "walnut.tres") as StandardMaterial3D
	var travertine := load(FINISHES + "travertine.tres") as Material
	var brass := _load_brass()
	var counter_mat: Material = materials.get("limestone_tile", travertine)
	var furniture_mats := _furniture_materials(materials, walnut, counter_mat, brass)

	# 1) Architectural walnut bookcases recessed inside Far West Study plaster arches + Library Divider at X = -18.60.
	var bookcase_specs: Array[Dictionary] = [
		{
			"x": -28.76, "z": -2.42, "yaw": PI * 0.5, "bays": 5, "rows": 6, "double_sided": false,
			"layouts": [[".V...", "..sV.", "V...V", ".sVs.", "...V.", "sV.s."]],
		},
		{
			"x": -28.76, "z": 2.42, "yaw": PI * 0.5, "bays": 5, "rows": 6, "double_sided": false,
			"layouts": [["...V.", "s..Vs", "V...V", ".sV.s", ".V...", "sVs.."]],
		},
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
		villa,
		bookcase_specs,
		walnut,
		counter_mat,
		brass,
		Bookcase.halo_material(2.2),
		furniture_mats["bronze"],
		Color(0.98, 0.94, 0.88),
		TEXELS["Library"]
	)

	# 2) 48-edition hardcover books, leaning stacks, turned Mediterranean stoneware vases on shelves,
	# plus art-book stacks & ceramic vessels resting flush on both fluted limestone coffee tables.
	var meridian_books := Bindery.load_meridian_books_mesh()
	var raw_shelves: Array = lib_info["shelves"]
	var shelves: Array[Dictionary] = []
	shelves.assign(raw_shelves)
	var tabletop_vignettes: Array[Dictionary] = [
		{
			"pos": Vector3(-15.50, 0.390, -0.35),
			"yaw": 0.28,
			"books": 3,
			"book_offset": Vector3(-0.15, 0.0, 0.09),
			"vase_offset": Vector3(0.19, 0.0, -0.10),
			"vase_index": 1,
		},
		{
			"pos": Vector3(14.05, 0.380, -1.85),
			"yaw": -0.34,
			"books": 2,
			"book_offset": Vector3(-0.12, 0.0, -0.07),
			"vase_offset": Vector3(0.15, 0.0, 0.09),
			"vase_index": 4,
		},
	]
	Bindery.new().build_mounted(
		villa,
		shelves,
		furniture_mats,
		meridian_books,
		7419,
		tabletop_vignettes
	)

	# 3) Stitched basket-twill coastal cushions fitted flush inside Costa's honey-cedar lounge frames.
	# Palette: warm linen ivory (eee6d6), Aegean slate blue (4a687c), terracotta rust (b96241), sage olive (6c7c63).
	var cushion_placements: Array[Dictionary] = [
		# Fireside Lounge (matches art/costa/build_villa.py build_salon coordinates exactly)
		{"x": -15.50, "z": -2.00, "yaw": 0.0, "seats": 2, "dye": "eee6d6", "throws": ["4a687c", "b96241"]},
		{"x": -17.00, "z": -0.35, "yaw": 1.42, "seats": 1, "dye": "4a687c", "throws": ["eee6d6"]},
		{"x": -13.85, "z": -0.35, "yaw": -1.42, "seats": 1, "dye": "b96241", "throws": ["eee6d6"]},
		{"x": -16.85, "z": 1.45, "yaw": 2.45, "seats": 1, "dye": "6c7c63", "throws": ["eee6d6"]},
		# East Sea-View Lounge Nook
		{"x": 14.25, "z": -3.30, "yaw": -0.22, "seats": 1, "dye": "eee6d6", "throws": ["4a687c"]},
		{"x": 15.20, "z": -0.65, "yaw": -2.35, "seats": 1, "dye": "4a687c", "throws": ["b96241"]},
	]
	Upholstery.new().build_open_frame_cushions(villa, cushion_placements)


func _load_brass() -> Material:
	if ResourceLoader.exists(FINISHES + "brass.tres"):
		return load(FINISHES + "brass.tres") as Material
	return load(MERIDIAN_BRASS) as Material


func _furniture_materials(
	existing: Dictionary[String, Material],
	walnut: Material,
	counter: Material,
	brass: Material
) -> Dictionary[String, Material]:
	var mats: Dictionary[String, Material] = {}
	for key: String in existing:
		mats[key] = existing[key]
	mats["walnut"] = walnut
	mats["travertine"] = counter
	mats["brass"] = brass
	mats["bronze"] = Bookcase.bronze_material()

	# Mediterranean ceramic & chalk-clay glazes for turned shelf & tabletop pottery.
	var glaze_colors := {
		"ink": Color("2a3a47"),
		"paper": Color("eae2d5"),
		"wine": Color("8f4832"),
		"sage": Color("5f7058"),
	}
	var felt := load(FINISHES + "felt.tres") as StandardMaterial3D
	for key: String in glaze_colors:
		var mat := felt.duplicate() as StandardMaterial3D
		mat.resource_name = key
		mat.albedo_texture = null
		mat.albedo_color = glaze_colors[key]
		mat.roughness = 0.68 if key in ["ink", "wine"] else 0.78
		mat.rim_enabled = false
		mats[key] = mat

	return mats


func _finish(key: String, original: StandardMaterial3D) -> Material:
	# Bind real Costa & shared PBR finishes from res://decor/finishes/<key>.tres whenever present.
	var lib_path := FINISHES + key + ".tres"
	if key in [
		"limestone_tile", "lime_plaster", "coastal_cedar", "terracotta_tile",
		"cliff_limestone", "coastal_rug", "walnut", "oak", "travertine", "felt", "brass",
	]:
		if ResourceLoader.exists(lib_path):
			return load(lib_path) as Material

	if key == "brass":
		return _load_brass()

	if key == "cedar_beam":
		var base_path := FINISHES + ("coastal_cedar.tres" if ResourceLoader.exists(FINISHES + "coastal_cedar.tres") else "nordic_cedar.tres")
		var beam := (load(base_path) as StandardMaterial3D).duplicate() as StandardMaterial3D
		beam.resource_name = "cedar_beam"
		beam.albedo_color = Color(0.74, 0.58, 0.42)
		beam.normal_scale = 0.90
		beam.roughness = 0.64
		beam.uv1_scale = Vector3(0.55, 0.55, 1.0)
		return beam

	# Clean temporary Mediterranean PBR fallbacks while Track B finishes run in parallel.
	# Plaster fallbacks keep ao_enabled = false; limestone floor fallbacks keep normal_scale <= 0.24.
	if key == "limestone_tile":
		var stone := (load(FINISHES + "travertine.tres") as StandardMaterial3D).duplicate() as StandardMaterial3D
		stone.resource_name = "limestone_tile"
		stone.albedo_color = Color(0.95, 0.91, 0.84)
		stone.roughness_texture = null
		stone.roughness = 0.56
		stone.normal_scale = 0.22
		stone.ao_enabled = false
		stone.ao_texture = null
		stone.uv1_scale = Vector3(0.62, 0.62, 1.0)
		return stone

	if key == "lime_plaster":
		var plaster := (load(FINISHES + "travertine.tres") as StandardMaterial3D).duplicate() as StandardMaterial3D
		plaster.resource_name = "lime_plaster"
		plaster.albedo_texture = null
		plaster.albedo_color = Color(0.95, 0.91, 0.85)
		plaster.roughness_texture = null
		plaster.roughness = 0.88
		plaster.normal_scale = 0.14
		plaster.ao_enabled = false
		plaster.ao_texture = null
		plaster.uv1_scale = Vector3(0.55, 0.55, 1.0)
		return plaster

	if key == "coastal_cedar":
		var cedar := (load(FINISHES + "nordic_cedar.tres") as StandardMaterial3D).duplicate() as StandardMaterial3D
		cedar.resource_name = "coastal_cedar"
		cedar.albedo_color = Color(0.90, 0.74, 0.56)
		cedar.roughness = 0.60
		cedar.normal_scale = 0.72
		cedar.uv1_scale = Vector3(0.68, 0.68, 1.0)
		return cedar

	if key == "terracotta_tile":
		var terra := (load(FINISHES + "travertine.tres") as StandardMaterial3D).duplicate() as StandardMaterial3D
		terra.resource_name = "terracotta_tile"
		terra.albedo_color = Color(0.74, 0.48, 0.34)
		terra.roughness_texture = null
		terra.roughness = 0.66
		terra.normal_scale = 0.16
		terra.ao_enabled = false
		terra.ao_texture = null
		terra.uv1_scale = Vector3(1.10, 1.10, 1.0)
		return terra

	if key == "cliff_limestone":
		var cliff := (load(FINISHES + "alpine_stone.tres") as StandardMaterial3D).duplicate() as StandardMaterial3D
		cliff.resource_name = "cliff_limestone"
		cliff.albedo_color = Color(0.85, 0.78, 0.67)
		cliff.roughness_texture = null
		cliff.roughness = 0.88
		cliff.normal_scale = 1.65
		cliff.uv1_scale = Vector3(0.92, 0.92, 1.0)
		return cliff

	if key == "coastal_rug":
		var rug := (load(FINISHES + "jute_rug.tres") as StandardMaterial3D).duplicate() as StandardMaterial3D
		rug.resource_name = "coastal_rug"
		rug.albedo_color = Color(0.93, 0.87, 0.78)
		rug.roughness_texture = null
		rug.roughness = 0.92
		rug.uv1_scale = Vector3(2.6, 2.6, 1.0)
		return rug

	if key == "glass":
		var glass := StandardMaterial3D.new()
		glass.resource_name = "glass"
		glass.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		glass.albedo_color = Color(0.84, 0.93, 0.98, 0.05)
		glass.roughness = 0.06
		glass.metallic = 0.0
		glass.metallic_specular = 0.05
		glass.cull_mode = BaseMaterial3D.CULL_DISABLED
		return glass

	if key == "infinity_water":
		var water := StandardMaterial3D.new()
		water.resource_name = "infinity_water"
		water.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		water.albedo_color = Color(0.14, 0.56, 0.62, 0.72)
		water.roughness = 0.04
		water.metallic = 0.05
		water.metallic_specular = 0.92
		water.clearcoat_enabled = true
		water.clearcoat = 0.85
		water.clearcoat_roughness = 0.05
		return water

	if key == "linen_fabric":
		var linen := (load(FINISHES + "felt.tres") as StandardMaterial3D).duplicate() as StandardMaterial3D
		linen.resource_name = "linen_fabric"
		linen.albedo_texture = load("res://decor/furniture/twill_color.res") as Texture2D
		linen.roughness_texture = linen.albedo_texture
		linen.normal_texture = load("res://decor/furniture/twill_normal.res") as Texture2D
		linen.albedo_color = Color(0.95, 0.91, 0.84)
		linen.roughness = 0.88
		linen.normal_scale = 0.42
		linen.uv1_scale = Vector3(4.5, 4.5, 1.0)
		linen.vertex_color_use_as_albedo = false
		linen.rim_enabled = true
		linen.rim = 0.14
		linen.rim_tint = 0.45
		return linen

	if key == "bronze_frame":
		original.albedo_color = Color(0.11, 0.095, 0.082)
		original.metallic = 0.78
		original.roughness = 0.38
		return original

	if key in EMISSION:
		original.emission_enabled = true
		if key == "alabaster_glass":
			original.albedo_color = Color(1.0, 0.93, 0.80)
			original.emission = Color(1.0, 0.87, 0.66)
			original.roughness = 0.36
		elif key == "ember":
			original.albedo_color = Color(0.95, 0.24, 0.03)
			original.emission = Color(0.95, 0.22, 0.025)
		else:
			original.emission = original.albedo_color
		original.emission_energy_multiplier = EMISSION[key]
		return original

	if key == "terracotta_pot":
		var pot := (load(FINISHES + "felt.tres") as StandardMaterial3D).duplicate() as StandardMaterial3D
		pot.resource_name = "terracotta_pot"
		pot.albedo_texture = null
		pot.albedo_color = Color(0.64, 0.40, 0.28)
		pot.roughness = 0.80
		pot.normal_scale = 0.32
		pot.rim_enabled = false
		return pot

	if key == "stoneware":
		var pot := (load(FINISHES + "felt.tres") as StandardMaterial3D).duplicate() as StandardMaterial3D
		pot.resource_name = "stoneware"
		pot.albedo_texture = null
		pot.albedo_color = Color(0.21, 0.20, 0.195)
		pot.roughness = 0.74
		pot.normal_scale = 0.30
		pot.rim_enabled = false
		return pot

	if key == "olive_bark":
		var bark := (load(FINISHES + "felt.tres") as StandardMaterial3D).duplicate() as StandardMaterial3D
		bark.resource_name = "olive_bark"
		bark.albedo_texture = null
		bark.albedo_color = Color(0.52, 0.48, 0.42)
		bark.metallic_specular = 0.16
		bark.roughness = 0.90
		bark.normal_scale = 0.45
		bark.rim_enabled = false
		return bark

	if key == "split_wood":
		var split := (load(FINISHES + "felt.tres") as StandardMaterial3D).duplicate() as StandardMaterial3D
		split.resource_name = "split_wood"
		split.albedo_texture = null
		split.albedo_color = Color(0.70, 0.58, 0.44)
		split.metallic_specular = 0.16
		split.roughness = 0.88
		split.normal_scale = 0.45
		split.rim_enabled = false
		return split

	if key == "hearth_ash":
		var ash := (load(FINISHES + "travertine.tres") as StandardMaterial3D).duplicate() as StandardMaterial3D
		ash.resource_name = "hearth_ash"
		ash.albedo_texture = null
		ash.albedo_color = Color(0.042, 0.038, 0.036)
		ash.metallic_specular = 0.12
		ash.roughness_texture = null
		ash.roughness = 0.98
		ash.normal_scale = 1.10
		ash.ao_enabled = false
		ash.ao_texture = null
		return ash

	return original
