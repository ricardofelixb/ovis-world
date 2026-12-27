extends SceneTree

# After exporting assets/vinter/cabin.glb, run from the repository root:
#   tools/godot.sh --headless --path game --script ../art/vinter/pack_cabin.gd
# Packs the budgeted GLB interchange into a compressed runtime PackedScene with
# Nordic PBR finishes bound, shared bookcases/48-edition books/pottery/twill
# cushions mounted onto Vinter's Scandinavian pale-cedar lounge frames,
# lightmap_size_hint per part, and trimesh collision on solid meshes.
const Bookcase = preload("../furniture/bookcase.gd")
const Bindery = preload("../furniture/bindery.gd")
const Upholstery = preload("../furniture/upholstery.gd")

const OUTPUT := "res://worlds/vinter/cabin.scn"
const FINISHES := "res://decor/finishes/"
const MERIDIAN_BRASS := "res://worlds/meridian/brass.tres"

const TEXELS := {
	"Floor": 2048,
	"Runner": 640,
	"Foundation": 2048,
	"Columns": 1024,
	"Mullions": 1152,
	"Glazing": 512,
	"Walls": 1152,
	"Screens": 512,
	"Hearth": 1024,
	"RoofSoffit": 2048,
	"RoofTrusses": 2048,
	"RoofOuter": 2048,
	"RoofSnow": 2048,
	"Lanterns": 384,
	"BoardFrame": 384,
	"RackConsole": 384,
	"LiftTotem": 256,
	"SettingsTotem": 256,
	"Rugs": 640,
	"PlanterPots": 256,
	"Salon": 768,
	"Library": 1024,
	"Porch": 768,
	"PorchRoof": 640,
}

const COLLISION_PARTS := [
	"Floor",
	"Runner",
	"Foundation", # The existing rim beam bridges slate and porch boards.
	"Columns",
	"Walls",
	"Screens",
	"Hearth",
	"Glazing",
	"Mullions",
	"BoardFrame",
	"RackConsole",
	"LiftTotem",
	"SettingsTotem",
	"PlanterPots",
	"Salon",
	"Porch",
	"Sidelights",
	"LakeDoor",
]

const EMISSION := {
	"ember": 2.2,
	"lamp": 3.4,
	"opal_glass": 1.35,
	"halo": 1.9,
}


func _initialize() -> void:
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	var source := ProjectSettings.globalize_path("res://../assets/vinter/cabin.glb")
	var error := doc.append_from_file(source, state)
	if error != OK:
		push_error("pack_cabin: failed to load %s (err %d)" % [source, error])
		quit(error)
		return

	var cabin := doc.generate_scene(state)
	cabin.name = "Cabin"
	var materials: Dictionary[String, Material] = {}

	for part: MeshInstance3D in cabin.find_children("*", "MeshInstance3D", true, false):
		var mesh := part.mesh as ArrayMesh
		var label := str(part.name).trim_prefix("SM_")
		part.name = label
		var size: int = TEXELS.get(label, 512)
		mesh.lightmap_size_hint = Vector2i.ONE * size
		part.gi_mode = GeometryInstance3D.GI_MODE_STATIC
		# Preserve the two interior bakes. The extension samples live lighting.
		if label in ["Porch", "PorchRoof", "LakeDoor", "Sidelights"]:
			part.gi_mode = GeometryInstance3D.GI_MODE_DYNAMIC
		if label in ["Glazing", "LakeDoor", "Sidelights"]:
			part.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

		for surface in mesh.get_surface_count():
			var original := mesh.surface_get_material(surface) as StandardMaterial3D
			var key := original.resource_name if original else ""
			if key not in materials:
				materials[key] = _finish(key, original)
			mesh.surface_set_material(surface, materials[key])

		part.owner = cabin
		if label in COLLISION_PARTS:
			part.create_trimesh_collision()
			for child in part.find_children("*", "Node", true, false):
				child.owner = cabin

	_mount_furniture(cabin, materials)

	var out_dir := ProjectSettings.globalize_path("res://worlds/vinter")
	DirAccess.make_dir_recursive_absolute(out_dir)

	var scene := PackedScene.new()
	error = scene.pack(cabin)
	if error == OK:
		error = ResourceSaver.save(scene, OUTPUT, ResourceSaver.FLAG_COMPRESS)
	cabin.free()
	quit(error)


func _mount_furniture(cabin: Node, materials: Dictionary[String, Material]) -> void:
	var walnut := load(FINISHES + "walnut.tres") as StandardMaterial3D
	var travertine := load(FINISHES + "travertine.tres") as Material
	var brass := load(MERIDIAN_BRASS) as Material
	var counter_mat: Material = materials.get("slate_tile", travertine)
	var furniture_mats := _furniture_materials(materials, walnut, counter_mat, brass)

	# 1) Architectural modular bookcases clearing roof_soffit_y and wing tie beams (3.74m < 4.11m).
	# South Fireside wall houses SM_Hearth, so bookcases sit at Far West Study & Study/Lounge Divider.
	var bookcase_specs: Array[Dictionary] = [
		# Twin Far West Hearth Study bookcases flanking (-29.0, 0.0) gable post
		{
			"x": -28.88, "z": -2.42, "yaw": PI * 0.5, "bays": 5, "rows": 6, "double_sided": false,
			"layouts": [[".V...", "..sV.", "V...V", ".sVs.", "...V.", "sV.s."]],
		},
		{
			"x": -28.88, "z": 2.42, "yaw": PI * 0.5, "bays": 5, "rows": 6, "double_sided": false,
			"layouts": [["...V.", "s..Vs", "V...V", ".sV.s", ".V...", "sVs.."]],
		},
		# Double-sided Study/Lounge Library Divider at X = -18.60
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
		cabin,
		bookcase_specs,
		walnut,
		counter_mat,
		brass,
		Bookcase.halo_material(2.4),
		furniture_mats["bronze"],
		Color(0.95, 0.90, 0.85),
		TEXELS["Library"]
	)

	# 2) 48-edition hardcover books, leaning stacks, turned ceramic vases on shelves,
	# plus art-book stacks & stoneware vessels resting flush on both Nordic coffee tables.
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
		cabin,
		shelves,
		furniture_mats,
		meridian_books,
		6283,
		tabletop_vignettes
	)

	# 3) Puffed basket-twill seat/back cushions + pinched throw pillows fitted flush inside
	# Vinter's open-frame Scandinavian pale-cedar armchairs and 2-seat fireside sofa (SM_Salon).
	# Palette: oatmeal cream (eae0cd), deep forest pine (3d584b), cinnamon rust (c9663c), slate charcoal (475059).
	var cushion_placements: Array[Dictionary] = [
		# Fireside Lounge (matches art/vinter/build_cabin.py build_salon coordinates exactly)
		{"x": -15.50, "z": -2.00, "yaw": 0.0, "seats": 2, "dye": "3d584b", "throws": ["c9663c", "ede3cf"]},
		{"x": -17.00, "z": -0.35, "yaw": 1.42, "seats": 1, "dye": "eae0cd", "throws": ["3d584b"]},
		{"x": -13.85, "z": -0.35, "yaw": -1.42, "seats": 1, "dye": "c9663c", "throws": ["ede3cf"]},
		{"x": -16.85, "z": 1.45, "yaw": 2.45, "seats": 1, "dye": "eae0cd", "throws": ["475059"]},
		# Covered lake porch (build_porch)
		{"x": 2.85, "z": -7.45, "yaw": PI - 0.22, "seats": 1, "dye": "c9663c", "throws": ["ede3cf"]},
		{"x": 4.65, "z": -7.45, "yaw": PI + 0.22, "seats": 1, "dye": "3d584b", "throws": ["c9663c"]},
		# East Pine Lounge Nook (unobstructed wood-stove sightline!)
		{"x": 14.25, "z": -3.30, "yaw": -0.22, "seats": 1, "dye": "eae0cd", "throws": ["c9663c"]},
		{"x": 15.20, "z": -0.65, "yaw": -2.35, "seats": 1, "dye": "475059", "throws": ["ede3cf"]},
	]
	Upholstery.new().build_open_frame_cushions(cabin, cushion_placements)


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

	# Nordic ceramic stoneware glazes for turned pottery vases.
	var glaze_colors := {
		"ink": Color("1f2429"),
		"paper": Color("e3dacb"),
		"wine": Color("72352a"),
		"sage": Color("3f574b"),
	}
	var felt := load(FINISHES + "felt.tres") as StandardMaterial3D
	for key: String in glaze_colors:
		var mat := felt.duplicate() as StandardMaterial3D
		mat.resource_name = key
		mat.albedo_texture = null
		mat.albedo_color = glaze_colors[key]
		mat.roughness = 0.64 if key in ["ink", "wine"] else 0.74
		mat.rim_enabled = false
		mats[key] = mat

	return mats


func _finish(key: String, original: StandardMaterial3D) -> Material:
	# Bind real Vinter/shared PBR finishes from res://decor/finishes/<key>.tres whenever present.
	var lib_path := FINISHES + key + ".tres"
	if key in [
		"nordic_cedar", "alpine_stone", "fresh_snow", "slate_tile",
		"charred_wood", "wool_rug", "oak", "walnut", "travertine", "felt", "concrete", "jute_rug",
	]:
		if ResourceLoader.exists(lib_path):
			return load(lib_path) as Material

	if key == "brass":
		return load(MERIDIAN_BRASS) as Material

	if key == "timber_beam":
		var beam := (load(FINISHES + "nordic_cedar.tres") as StandardMaterial3D).duplicate() as StandardMaterial3D
		beam.resource_name = "timber_beam"
		beam.albedo_color = Color(0.84, 0.77, 0.68)
		beam.normal_scale = 0.95
		beam.uv1_scale = Vector3(0.52, 0.52, 1.0)
		return beam

	# Tasteful PBR fallbacks while Track A finishes run in parallel.
	if key == "nordic_cedar":
		var cedar := (load(FINISHES + "oak.tres") as ShaderMaterial).duplicate() as ShaderMaterial
		cedar.resource_name = "nordic_cedar"
		cedar.set_shader_parameter("tint", Color(1.52, 1.34, 1.10))
		return cedar

	if key == "alpine_stone":
		var stone := (load(FINISHES + "travertine.tres") as StandardMaterial3D).duplicate() as StandardMaterial3D
		stone.resource_name = "alpine_stone"
		stone.albedo_color = Color(0.47, 0.46, 0.43)
		stone.roughness_texture = null
		stone.roughness = 0.89
		stone.normal_scale = 2.0
		stone.uv1_scale = Vector3(1.15, 1.15, 1.0)
		return stone

	if key == "slate_tile":
		var slate := (load(FINISHES + "travertine.tres") as StandardMaterial3D).duplicate() as StandardMaterial3D
		slate.resource_name = "slate_tile"
		slate.albedo_color = Color(0.22, 0.25, 0.29)
		slate.roughness_texture = null
		slate.roughness = 0.42
		slate.normal_scale = 0.65
		slate.uv1_scale = Vector3(0.75, 0.75, 1.0)
		return slate

	if key == "fresh_snow":
		var snow := (load(FINISHES + "felt.tres") as StandardMaterial3D).duplicate() as StandardMaterial3D
		snow.resource_name = "fresh_snow"
		snow.albedo_texture = null
		snow.albedo_color = Color(0.95, 0.97, 1.0)
		snow.roughness = 0.74
		snow.normal_scale = 0.25
		snow.rim_enabled = true
		snow.rim = 0.22
		snow.rim_tint = 0.85
		return snow

	if key == "charred_wood":
		var charred := (load(FINISHES + "walnut.tres") as StandardMaterial3D).duplicate() as StandardMaterial3D
		charred.resource_name = "charred_wood"
		charred.albedo_color = Color(0.20, 0.18, 0.17)
		charred.roughness_texture = null
		charred.roughness = 0.82
		charred.uv1_scale = Vector3(0.75, 1.25, 1.0)
		return charred

	if key == "wool_rug":
		var rug := (load(FINISHES + "jute_rug.tres") as StandardMaterial3D).duplicate() as StandardMaterial3D
		rug.resource_name = "wool_rug"
		rug.albedo_color = Color(0.96, 0.93, 0.87)
		rug.roughness_texture = null
		rug.roughness = 0.92
		rug.uv1_scale = Vector3(2.8, 2.8, 1.0)
		return rug

	if key == "glass":
		var glass := StandardMaterial3D.new()
		glass.resource_name = "glass"
		glass.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		glass.albedo_color = Color(0.84, 0.91, 0.97, 0.055)
		glass.roughness = 0.08
		glass.metallic = 0.0
		glass.metallic_specular = 0.05
		glass.cull_mode = BaseMaterial3D.CULL_DISABLED
		return glass

	if key == "black_iron":
		original.albedo_color = Color(0.065, 0.068, 0.075)
		original.metallic = 0.82
		original.roughness = 0.44
		return original

	if key in EMISSION:
		original.emission_enabled = true
		if key == "opal_glass":
			original.albedo_color = Color(1.0, 0.90, 0.74)
			original.emission = Color(1.0, 0.84, 0.62)
			original.roughness = 0.40
		elif key == "ember":
			original.albedo_color = Color(0.95, 0.24, 0.03)
			original.emission = Color(0.95, 0.22, 0.025)
		else:
			original.emission = original.albedo_color
		original.emission_energy_multiplier = EMISSION[key]
		return original

	if key == "birch_bark":
		var bark := (load(FINISHES + "felt.tres") as StandardMaterial3D).duplicate() as StandardMaterial3D
		bark.resource_name = "birch_bark"
		bark.albedo_texture = null
		bark.albedo_color = Color(0.76, 0.72, 0.66)
		bark.metallic_specular = 0.18
		bark.roughness = 0.90
		bark.normal_scale = 0.45
		bark.rim_enabled = false
		return bark

	if key == "split_wood":
		var split := (load(FINISHES + "felt.tres") as StandardMaterial3D).duplicate() as StandardMaterial3D
		split.resource_name = "split_wood"
		split.albedo_texture = null
		split.albedo_color = Color(0.64, 0.54, 0.42)
		split.metallic_specular = 0.18
		split.roughness = 0.90
		split.normal_scale = 0.45
		split.rim_enabled = false
		return split

	if key == "stoneware":
		var pot := (load(FINISHES + "felt.tres") as StandardMaterial3D).duplicate() as StandardMaterial3D
		pot.resource_name = "stoneware"
		pot.albedo_texture = null
		pot.albedo_color = Color(0.16, 0.17, 0.185)
		pot.roughness = 0.72
		pot.normal_scale = 0.30
		pot.rim_enabled = false
		return pot

	if key == "plaster":
		var plaster := (load(FINISHES + "travertine.tres") as StandardMaterial3D).duplicate() as StandardMaterial3D
		plaster.resource_name = "plaster"
		plaster.albedo_texture = null
		plaster.albedo_color = Color(0.90, 0.87, 0.82)
		plaster.roughness_texture = null
		plaster.roughness = 0.88
		plaster.normal_scale = 0.14
		plaster.ao_enabled = false
		plaster.ao_texture = null
		plaster.uv1_scale = Vector3(0.65, 0.65, 1.0)
		return plaster

	if key == "hearth_ash":
		var ash := (load(FINISHES + "travertine.tres") as StandardMaterial3D).duplicate() as StandardMaterial3D
		ash.resource_name = "hearth_ash"
		ash.albedo_texture = null
		ash.albedo_color = Color(0.038, 0.036, 0.035)
		ash.metallic_specular = 0.12
		ash.roughness_texture = null
		ash.roughness = 0.98
		ash.normal_scale = 1.15
		return ash

	return original
