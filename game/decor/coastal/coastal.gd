extends Node3D

# Mirrors District's, Jungle's, and Alpine's visibility layer (render layer 6 = bitmask 1 << 5)
# so the main camera and sky probes render Costa's coastal mountain & ocean exterior while
# interior-only reflection probes cleanly skip exterior geometry via ~District.DISTRICT_LAYER.
const COASTAL_LAYER := 1 << 5
const OCEAN_LEVEL := -20.0

# Villa clearance box: X in [-30.5, 18.2], Z in [-10.2, 7.0], Y >= -5.5 (including infinity terrace to Z = -9.8).
# Kept 100% free of terrain, cliffs, boulders, walls, cypresses, pines, bougainvillea, and scrub.
const CLEARANCE_BOX := AABB(Vector3(-30.5, -5.5, -10.2), Vector3(48.7, 24.0, 17.2))
const CLEARANCE_MARGIN := 0.35

# Open north sea vista corridor: X in [-16.0, +16.0], Z in [-260.0, -10.2], Y >= OCEAN_LEVEL + 0.2.
# Zero above-water trees, boulders, walls, or cliff outcrops may encroach so the panoramic window
# opens cleanly onto the shimmering turquoise cove, Aegean sea, luxury yacht, sailboat, and wide sky.
# (Genuinely submerged seabed boulders sit strictly below OCEAN_LEVEL - 1.2.)
const VISTA_CORRIDOR := AABB(Vector3(-16.0, OCEAN_LEVEL + 0.2, -260.0), Vector3(32.0, 85.0, 249.8))

const YACHT_BASE_POS := Vector3(10.0, OCEAN_LEVEL, -246.0)
const YACHT_BASE_YAW := -0.30
const YACHT_SCALE := Vector3(0.92, 0.92, 0.92)

const SAILBOAT_BASE_POS := Vector3(39.0, OCEAN_LEVEL, -268.0)
const SAILBOAT_BASE_YAW := 0.56
const SAILBOAT_SCALE := Vector3(1.10, 1.10, 1.10)

const KIT_SCENE := preload("res://decor/coastal/coastal_kit.scn")
const SEA_SHADER := preload("res://decor/coastal/mediterranean_sea.gdshader")
const CLIFF_SHADER := preload("res://decor/coastal/cliff_rock.gdshader")
const FOLIAGE_SHADER := preload("res://decor/coastal/coastal_foliage.gdshader")
const STATIC_FOLIAGE_SHADER := preload("res://decor/coastal/coastal_static.gdshader")
const YACHT_GLASS_SHADER := preload("res://decor/coastal/yacht_glass.gdshader")

# Retain the grid during placement so roots land on the rendered triangles.
var _grid_x := PackedFloat32Array()
var _grid_z := PackedFloat32Array()
var _heights := PackedFloat32Array()
var _erosion := FastNoiseLite.new()
var _rng := RandomNumberGenerator.new()
var _kit_meshes: Dictionary[String, ArrayMesh] = {}
var _kit_aabbs: Dictionary[String, AABB] = {}

var _terrain_mat := ShaderMaterial.new()
var _island_mat := ShaderMaterial.new()
var _cliff_mat := ShaderMaterial.new()
var _sea_mat := ShaderMaterial.new()
var _yacht_glass_mat := ShaderMaterial.new()

var _bark_mat := StandardMaterial3D.new()
var _pine_bark_mat := StandardMaterial3D.new()
var _yacht_white_mat := StandardMaterial3D.new()
var _yacht_dark_mat := StandardMaterial3D.new()
var _yacht_teak_mat := StandardMaterial3D.new()
var _yacht_cushion_mat := StandardMaterial3D.new()
var _yacht_chrome_mat := StandardMaterial3D.new()
var _sail_canvas_mat := StandardMaterial3D.new()

var _bark_textured := false
var _pine_bark_textured := false
var _foliage_mats: Dictionary[String, ShaderMaterial] = {}
var _static_foliage_mats: Dictionary[String, ShaderMaterial] = {}

var _yacht_node: MeshInstance3D = null
var _sailboat_node: MeshInstance3D = null
var _yacht_night_light: OmniLight3D = null
var _yacht_underwater_light: SpotLight3D = null
var _low_detail_nodes: Array[Node3D] = []
var _placed_bounds: Array[Dictionary] = []

var _bob_time := 0.0
var _hour := 13.5
var _rain := 0.0
var _daylight := 1.0
var _golden_hour := 0.0
var _cabin_glow := 0.0
var _sun_dir := Vector3(0.35, 0.58, -0.74).normalized()
var _sun_color := Color(1.0, 0.96, 0.88)
var _fog_color := Color(0.76, 0.85, 0.94)
var _sky_tint := Color(0.42, 0.68, 0.92)
var _reduced_motion := false
var _low_detail := false
var _reflections := true


func _init() -> void:
	_erosion.seed = 7231
	_erosion.frequency = 0.054
	_erosion.fractal_octaves = 4
	_erosion.fractal_gain = 0.52
	_setup_materials()
	_sync_atmosphere()


func _ready() -> void:
	_rng.seed = 628319
	_placed_bounds.clear()
	_low_detail_nodes.clear()
	_load_kit_meshes()
	_build_coastal_terrain()
	_build_mediterranean_sea()
	_build_distant_islands()
	_build_karst_outcrops_and_boulders()
	_build_dry_stone_walls_and_bougainvillea()
	_build_mediterranean_flora()
	_grid_x.clear()
	_grid_z.clear()
	_heights.clear()
	_build_hero_vessels()
	_apply_detail_visibility()
	_sync_atmosphere()


func _process(delta: float) -> void:
	if _reduced_motion:
		return
	_bob_time += delta
	_apply_vessel_bob(_bob_time)


# ---------------------------------------------------------------------------
# Public API (Alpine/Jungle parity + Costa coastal ocean/yacht/atmosphere API)
# ---------------------------------------------------------------------------

func set_hour(hour: float) -> void:
	_hour = fposmod(hour, 24.0)
	var noon := 12.0 - absf(_hour - 12.0)
	_daylight = smoothstep(4.6, 8.0, noon)
	var sun_elev := lerpf(-0.18, 0.68, _daylight)
	var az := ((_hour - 12.0) / 12.0) * PI * 0.86
	_sun_dir = Vector3(sin(az) * 0.80, maxf(0.05, sun_elev), -cos(az) * 0.60).normalized()
	var dusk := 4.0 * _daylight * (1.0 - _daylight)
	_golden_hour = clampf(dusk * (1.0 - _rain * 0.55), 0.0, 1.0)
	_cabin_glow = clampf(smoothstep(0.62, 0.08, _daylight), 0.0, 1.0)

	var day_sun := Color(1.0, 0.96, 0.89)
	var golden_sun := Color(1.0, 0.60, 0.36)
	var night_moon := Color(0.56, 0.72, 0.94)
	_sun_color = night_moon.lerp(day_sun.lerp(golden_sun, _golden_hour), _daylight)

	var day_fog := Color(0.76, 0.85, 0.94)
	var dusk_fog := Color(0.84, 0.60, 0.50)
	var night_fog := Color(0.045, 0.085, 0.165)
	_fog_color = night_fog.lerp(day_fog.lerp(dusk_fog, _golden_hour * 0.78), _daylight)

	var day_sky := Color(0.38, 0.66, 0.92)
	var dusk_sky := Color(0.52, 0.42, 0.62)
	var night_sky := Color(0.020, 0.050, 0.115)
	_sky_tint = night_sky.lerp(day_sky.lerp(dusk_sky, _golden_hour * 0.68), _daylight)
	_sync_atmosphere()


func set_rain(amount: float) -> void:
	_rain = clampf(amount, 0.0, 1.0)
	_sync_atmosphere()


func set_atmosphere(
	daylight: float,
	sun_dir: Vector3,
	sun_color: Color = Color(1.0, 0.96, 0.88),
	fog_color: Color = Color(0.76, 0.85, 0.94),
	sky_tint: Color = Color(0.42, 0.68, 0.92),
) -> void:
	_daylight = clampf(daylight, 0.0, 1.0)
	_sun_dir = sun_dir.normalized() if sun_dir.length_squared() > 0.001 else Vector3(0.35, 0.58, -0.74).normalized()
	_sun_color = sun_color
	_fog_color = fog_color
	_sky_tint = sky_tint
	var warmth := clampf((sun_color.r - sun_color.b) * 2.2, 0.0, 1.0)
	var twilight := 4.0 * _daylight * (1.0 - _daylight)
	var low_sun := 1.0 - smoothstep(0.05, 0.36, maxf(_sun_dir.y, 0.0))
	_golden_hour = clampf(maxf(twilight, low_sun * warmth * _daylight) * (1.0 - _rain * 0.45), 0.0, 1.0)
	_cabin_glow = clampf(smoothstep(0.62, 0.08, _daylight), 0.0, 1.0)
	_sync_atmosphere()


func set_reflections(enabled: bool) -> void:
	_reflections = enabled
	_sea_mat.set_shader_parameter(&"reflections", _reflections)


func set_low_detail(low: bool) -> void:
	_low_detail = low
	_apply_detail_visibility()
	_sync_atmosphere()


func set_reduced_motion(still: bool) -> void:
	_reduced_motion = still
	if _reduced_motion:
		_apply_vessel_bob(0.0, true)
	_sync_atmosphere()


func bind_pbr_textures(
	kind: String,
	color: Texture2D,
	normal: Texture2D = null,
	ao: Texture2D = null,
	uv_scale: float = 0.0,
) -> void:
	if color == null:
		return
	match kind:
		"cliff_limestone":
			for mat: ShaderMaterial in [_cliff_mat, _terrain_mat]:
				mat.set_shader_parameter(&"rock_albedo_tex", color)
				if normal != null:
					mat.set_shader_parameter(&"rock_normal_tex", normal)
				if ao != null:
					mat.set_shader_parameter(&"rock_ao_tex", ao)
					mat.set_shader_parameter(&"use_rock_ao", true)
				else:
					mat.set_shader_parameter(&"use_rock_ao", false)
				if uv_scale > 0.001:
					mat.set_shader_parameter(&"rock_uv_scale", uv_scale)
				mat.set_shader_parameter(&"use_rock_textures", true)
		"bark":
			_bark_textured = true
			_apply_standard_pbr(_bark_mat, color, normal, ao, uv_scale)
			_sync_atmosphere()
		"pine_bark":
			_pine_bark_textured = true
			_apply_standard_pbr(_pine_bark_mat, color, normal, ao, uv_scale)
			_sync_atmosphere()
		_:
			if _foliage_mats.has(kind):
				var fmat: ShaderMaterial = _foliage_mats[kind]
				fmat.set_shader_parameter(&"albedo_tex", color)
				if normal != null:
					fmat.set_shader_parameter(&"normal_tex", normal)
				fmat.set_shader_parameter(&"use_textures", true)
			if _static_foliage_mats.has(kind):
				var smat: ShaderMaterial = _static_foliage_mats[kind]
				smat.set_shader_parameter(&"albedo_tex", color)
				if normal != null:
					smat.set_shader_parameter(&"normal_tex", normal)
				smat.set_shader_parameter(&"use_textures", true)


func static_material_for_key(key: String) -> Material:
	if _static_foliage_mats.has(key):
		return _static_foliage_mats[key]
	return _material_for_key(key)


func get_placed_aabbs() -> Array[Dictionary]:
	return _placed_bounds


func get_clearance_violations() -> Array[Dictionary]:
	var violations: Array[Dictionary] = []
	for entry: Dictionary in _placed_bounds:
		var box: AABB = entry["aabb"]
		if box.intersects(CLEARANCE_BOX):
			violations.append(entry)
	return violations


func get_vista_violations() -> Array[Dictionary]:
	var violations: Array[Dictionary] = []
	for entry: Dictionary in _placed_bounds:
		var box: AABB = entry["aabb"]
		if box.intersects(VISTA_CORRIDOR):
			violations.append(entry)
	return violations


func get_kit_mesh_names() -> PackedStringArray:
	var names := PackedStringArray()
	for key: String in _kit_meshes.keys():
		names.append(key)
	names.sort()
	return names


func _apply_standard_pbr(
	mat: StandardMaterial3D,
	albedo: Texture2D,
	normal: Texture2D,
	ao: Texture2D,
	uv_scale: float,
) -> void:
	mat.albedo_texture = albedo
	mat.roughness_texture = albedo
	mat.roughness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_ALPHA
	if normal != null:
		mat.normal_enabled = true
		mat.normal_texture = normal
	if ao != null:
		mat.ao_enabled = true
		mat.ao_texture = ao
		mat.ao_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_RED
	if uv_scale > 0.001:
		mat.uv1_scale = Vector3(uv_scale, uv_scale, 1.0)


# ---------------------------------------------------------------------------
# Materials setup & atmosphere synchronization
# ---------------------------------------------------------------------------

func _setup_materials() -> void:
	_terrain_mat.shader = CLIFF_SHADER
	_terrain_mat.set_shader_parameter(&"surface_mode", 0)
	_terrain_mat.set_shader_parameter(&"ground_color", load("res://decor/finishes/mossy_rock_color.res"))
	_terrain_mat.set_shader_parameter(&"ground_normal", load("res://decor/finishes/mossy_rock_normal.res"))
	_terrain_mat.set_shader_parameter(&"ocean_level", OCEAN_LEVEL)

	_island_mat.shader = CLIFF_SHADER
	_island_mat.set_shader_parameter(&"surface_mode", 1)
	_island_mat.set_shader_parameter(&"ocean_level", OCEAN_LEVEL)

	_cliff_mat.shader = CLIFF_SHADER
	_cliff_mat.set_shader_parameter(&"surface_mode", 2)
	_cliff_mat.set_shader_parameter(&"ocean_level", OCEAN_LEVEL)

	_sea_mat.shader = SEA_SHADER
	_sea_mat.set_shader_parameter(&"ocean_level", OCEAN_LEVEL)
	_sea_mat.set_shader_parameter(&"yacht_pos", Vector2(YACHT_BASE_POS.x, YACHT_BASE_POS.z))
	_sea_mat.set_shader_parameter(&"yacht_yaw", YACHT_BASE_YAW)
	_sea_mat.set_shader_parameter(&"sailboat_pos", Vector2(SAILBOAT_BASE_POS.x, SAILBOAT_BASE_POS.z))
	_sea_mat.set_shader_parameter(&"sailboat_yaw", SAILBOAT_BASE_YAW)
	_sea_mat.set_shader_parameter(&"reflections", _reflections)

	_yacht_glass_mat.shader = YACHT_GLASS_SHADER

	_bark_mat.albedo_color = Color("544538")
	_bark_mat.roughness = 0.90
	_bark_mat.metallic_specular = 0.28

	_pine_bark_mat.albedo_color = Color("6e4a35")
	_pine_bark_mat.roughness = 0.86
	_pine_bark_mat.metallic_specular = 0.30

	_yacht_white_mat.albedo_color = Color("fbfaf7")
	_yacht_white_mat.roughness = 0.08
	_yacht_white_mat.metallic_specular = 0.85
	_yacht_white_mat.clearcoat_enabled = true
	_yacht_white_mat.clearcoat = 1.0
	_yacht_white_mat.clearcoat_roughness = 0.04

	_yacht_dark_mat.albedo_color = Color("16202c")
	_yacht_dark_mat.roughness = 0.18
	_yacht_dark_mat.metallic = 0.08
	_yacht_dark_mat.metallic_specular = 0.58

	_yacht_teak_mat.albedo_color = Color("966a41")
	_yacht_teak_mat.roughness = 0.62
	_yacht_teak_mat.metallic_specular = 0.34

	_yacht_cushion_mat.albedo_color = Color("ece6d8")
	_yacht_cushion_mat.roughness = 0.76
	_yacht_cushion_mat.metallic_specular = 0.22

	_yacht_chrome_mat.albedo_color = Color("d5dce3")
	_yacht_chrome_mat.roughness = 0.14
	_yacht_chrome_mat.metallic = 0.92
	_yacht_chrome_mat.metallic_specular = 0.82

	_sail_canvas_mat.albedo_color = Color("eeeae0")
	_sail_canvas_mat.roughness = 0.74
	_sail_canvas_mat.metallic_specular = 0.24

	var foliage_specs := {
		"cypress_foliage": {
			"kind": 0,
			"base": Color("0d2211"),
			"tip": Color("244120"),
			"sss": Color("2d4f22"),
			"rough": 0.64,
			"sway": 0.12,
		},
		"stone_pine_foliage": {
			"kind": 1,
			"base": Color("142b14"),
			"tip": Color("325224"),
			"sss": Color("446828"),
			"rough": 0.60,
			"sway": 0.10,
		},
		"olive_foliage": {
			"kind": 2,
			"base": Color("2e3c28"),
			"tip": Color("5e7152"),
			"sss": Color("6a7f56"),
			"rough": 0.56,
			"sway": 0.08,
		},
		"indoor_olive_foliage": {
			"kind": 2,
			"base": Color("2c3b26"),
			"tip": Color("5c7050"),
			"sss": Color("687e54"),
			"rough": 0.48,
			"sway": 0.0,
		},
		"bougainvillea_leaf": {
			"kind": 3,
			"base": Color("0e260c"),
			"tip": Color("214718"),
			"sss": Color("2f5d1e"),
			"rough": 0.48,
			"sway": 0.06,
		},
		"bougainvillea_blossom": {
			"kind": 4,
			"base": Color("7d0833"),
			"tip": Color("d81b60"),
			"sss": Color("f03e7d"),
			"rough": 0.54,
			"sway": 0.075,
		},
	}

	for key: String in foliage_specs.keys():
		var spec: Dictionary = foliage_specs[key]
		var base_c: Color = spec["base"]
		var tip_c: Color = spec["tip"]
		var sss_c: Color = spec["sss"]

		var mat := ShaderMaterial.new()
		mat.shader = FOLIAGE_SHADER
		mat.set_shader_parameter(&"foliage_kind", spec["kind"])
		mat.set_shader_parameter(&"base_tint", Vector3(base_c.r, base_c.g, base_c.b))
		mat.set_shader_parameter(&"tip_tint", Vector3(tip_c.r, tip_c.g, tip_c.b))
		mat.set_shader_parameter(&"backlight_tint", Vector3(sss_c.r, sss_c.g, sss_c.b))
		mat.set_shader_parameter(&"base_roughness", spec["rough"])
		mat.set_shader_parameter(&"sway_strength", spec["sway"])
		_foliage_mats[key] = mat

		# Static non-TIME twin for sheltered villa potted olive trees.
		var smat := ShaderMaterial.new()
		smat.shader = STATIC_FOLIAGE_SHADER
		smat.set_shader_parameter(&"base_tint", Vector3(base_c.r, base_c.g, base_c.b))
		smat.set_shader_parameter(&"tip_tint", Vector3(tip_c.r, tip_c.g, tip_c.b))
		smat.set_shader_parameter(&"backlight_tint", Vector3(sss_c.r, sss_c.g, sss_c.b))
		smat.set_shader_parameter(&"base_roughness", spec["rough"])
		_static_foliage_mats[key] = smat


func _sync_atmosphere() -> void:
	var sun_v := Vector3(_sun_color.r, _sun_color.g, _sun_color.b)
	var fog_v := Vector3(_fog_color.r, _fog_color.g, _fog_color.b)
	var sky_v := Vector3(_sky_tint.r, _sky_tint.g, _sky_tint.b)

	for smat: ShaderMaterial in [_terrain_mat, _island_mat, _cliff_mat]:
		smat.set_shader_parameter(&"rain_amount", _rain)
		smat.set_shader_parameter(&"daylight", _daylight)
		smat.set_shader_parameter(&"golden_hour", _golden_hour)
		smat.set_shader_parameter(&"sun_color", sun_v)
		smat.set_shader_parameter(&"fog_color", fog_v)
		smat.set_shader_parameter(&"sky_tint", sky_v)
		smat.set_shader_parameter(&"low_detail", _low_detail)

	var moon_dir := _sun_dir if _daylight < 0.25 else Vector3(0.26, 0.36, -0.89).normalized()
	_sea_mat.set_shader_parameter(&"hour", _hour)
	_sea_mat.set_shader_parameter(&"rain_amount", _rain)
	_sea_mat.set_shader_parameter(&"daylight", _daylight)
	_sea_mat.set_shader_parameter(&"golden_hour", _golden_hour)
	_sea_mat.set_shader_parameter(&"cabin_glow", _cabin_glow)
	_sea_mat.set_shader_parameter(&"sun_direction", _sun_dir)
	_sea_mat.set_shader_parameter(&"moon_direction", moon_dir)
	_sea_mat.set_shader_parameter(&"sun_color", sun_v)
	_sea_mat.set_shader_parameter(&"fog_color", fog_v)
	_sea_mat.set_shader_parameter(&"sky_tint", sky_v)
	_sea_mat.set_shader_parameter(&"still", _reduced_motion)
	_sea_mat.set_shader_parameter(&"low_detail", _low_detail)
	_sea_mat.set_shader_parameter(&"reflections", _reflections)

	_yacht_glass_mat.set_shader_parameter(&"daylight", _daylight)
	_yacht_glass_mat.set_shader_parameter(&"golden_hour", _golden_hour)
	_yacht_glass_mat.set_shader_parameter(&"cabin_glow", _cabin_glow)
	_yacht_glass_mat.set_shader_parameter(&"sky_tint", sky_v)
	_yacht_glass_mat.set_shader_parameter(&"fog_color", fog_v)

	if _yacht_night_light != null:
		_yacht_night_light.visible = _cabin_glow > 0.04 and not _low_detail
		_yacht_night_light.light_energy = 14.0 * _cabin_glow

	if _yacht_underwater_light != null:
		_yacht_underwater_light.visible = _cabin_glow > 0.04 and not _low_detail
		_yacht_underwater_light.light_energy = 7.0 * _cabin_glow

	for key: String in _foliage_mats.keys():
		var fmat: ShaderMaterial = _foliage_mats[key]
		fmat.set_shader_parameter(&"rain_amount", _rain)
		fmat.set_shader_parameter(&"daylight", _daylight)
		fmat.set_shader_parameter(&"golden_hour", _golden_hour)
		fmat.set_shader_parameter(&"sun_color", sun_v)
		fmat.set_shader_parameter(&"fog_color", fog_v)
		fmat.set_shader_parameter(&"still", _reduced_motion)
		fmat.set_shader_parameter(&"low_detail", _low_detail)

		var static_mat: ShaderMaterial = _static_foliage_mats[key]
		static_mat.set_shader_parameter(&"daylight", _daylight)
		static_mat.set_shader_parameter(&"golden_hour", _golden_hour)
		static_mat.set_shader_parameter(&"sun_color", sun_v)
		static_mat.set_shader_parameter(&"low_detail", _low_detail)

	if _bark_textured:
		_bark_mat.albedo_color = Color.WHITE.lerp(Color(0.68, 0.68, 0.70), _rain * 0.45)
		_bark_mat.roughness = 1.0
	else:
		_bark_mat.albedo_color = Color("544538").lerp(Color("342a22"), _rain * 0.45)
		_bark_mat.roughness = lerpf(0.90, 0.48, _rain)

	if _pine_bark_textured:
		_pine_bark_mat.albedo_color = Color.WHITE.lerp(Color(0.68, 0.68, 0.70), _rain * 0.45)
		_pine_bark_mat.roughness = 1.0
	else:
		_pine_bark_mat.albedo_color = Color("6e4a35").lerp(Color("452c1e"), _rain * 0.45)
		_pine_bark_mat.roughness = lerpf(0.86, 0.46, _rain)


func _apply_detail_visibility() -> void:
	for node: Node3D in _low_detail_nodes:
		node.visible = not _low_detail


# ---------------------------------------------------------------------------
# Kit loading & material binding
# ---------------------------------------------------------------------------

func _load_kit_meshes() -> void:
	var kit_root := KIT_SCENE.instantiate()
	for node: Node in kit_root.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		var src := mi.mesh as ArrayMesh
		if src == null:
			continue
		var label := str(mi.name)
		var copy := src.duplicate() as ArrayMesh
		for s: int in copy.get_surface_count():
			var orig := copy.surface_get_material(s)
			var mat_name := orig.resource_name if orig != null else "cliff_limestone"
			copy.surface_set_material(s, _material_for_key(mat_name))
		_kit_meshes[label] = copy
		_kit_aabbs[label] = copy.get_aabb()
	kit_root.free()


func _material_for_key(key: String) -> Material:
	match key:
		"cliff_limestone":
			return _cliff_mat
		"bark":
			return _bark_mat
		"pine_bark":
			return _pine_bark_mat
		"yacht_hull_white":
			return _yacht_white_mat
		"yacht_hull_dark":
			return _yacht_dark_mat
		"yacht_teak":
			return _yacht_teak_mat
		"yacht_cushion":
			return _yacht_cushion_mat
		"yacht_glass":
			return _yacht_glass_mat
		"yacht_chrome":
			return _yacht_chrome_mat
		"sail_canvas":
			return _sail_canvas_mat
		_:
			if _foliage_mats.has(key):
				return _foliage_mats[key]
			return _cliff_mat


# ---------------------------------------------------------------------------
# Analytic Mediterranean Cliffside Mountain, Headlands & Turquoise Cove Basin
# ---------------------------------------------------------------------------

func _west_headland_factor(x: float, z: float) -> float:
	# Dramatic towering Mediterranean karst limestone cliff curving along the WEST flank
	# (X < -20, curving north to Z = -265) and terminating in a stepped rocky promontory framing the cove!
	var t_n := clampf((-z - 18.0) / 238.0, 0.0, 1.0)
	var curve_x := -28.0 - 16.0 * sin(t_n * PI * 0.85) + 4.0 * smoothstep(0.68, 1.0, t_n)
	# Keep central cove beach indent around Z = -70..-135 so translucent turquoise cove glows!
	var beach_indent := 10.0 * exp(-pow((z + 95.0) / 42.0, 2.0))
	var edge_x := curve_x - beach_indent
	var west_in := smoothstep(edge_x + 12.0, edge_x - 24.0, x)
	var north_cut := 1.0 - smoothstep(-240.0, -278.0, z)
	var south_join := smoothstep(78.0, -8.0, z)
	return west_in * north_cut * south_join


func _east_headland_factor(x: float, z: float) -> float:
	# Stepped coastal limestone hillside & headland along the EAST flank (X > +19 to Z = -165),
	# sweeping generously eastward so the center-right & eastern Aegean horizon stays wide open!
	var t_n := clampf((-z - 10.0) / 150.0, 0.0, 1.0)
	var curve_x := 23.0 + 44.0 * pow(maxf(t_n, 1e-6), 0.88) + 8.0 * sin(t_n * PI)
	var east_in := smoothstep(curve_x - 7.0, curve_x + 26.0, x)
	var north_cut := 1.0 - smoothstep(-132.0, -168.0, z)
	var south_join := smoothstep(78.0, -6.0, z)
	return east_in * north_cut * south_join


# Tilt the bedding planes along the coast. Varying the height within each
# layer leaves flatter shelves between broken, steep limestone faces.
func _weathered_height(x: float, z: float, h: float) -> float:
	var fracture := _erosion.get_noise_2d(x * 1.4, z)
	var dip := 0.12 * x + 0.065 * z + 1.1 * fracture
	var layer := fposmod(h + dip, 3.6)
	var ledge := 3.6 * smoothstep(1.2, 2.4, layer) - layer
	var relief := 3.2 * fracture + 0.65 * ledge
	return h + relief * smoothstep(OCEAN_LEVEL - 1.8, OCEAN_LEVEL + 4.0, h)


func _channel_depth(x: float, z: float) -> float:
	# Keep shallow reefs at the sides. The channel winds out to open sea
	# and broadens past the two headlands.
	var center := 5.0 + 6.0 * sin(z * 0.047)
	var bank := absf(x - center) + 12.0 * _erosion.get_noise_2d(x, z)
	var width := 32.0 + 42.0 * smoothstep(-120.0, -260.0, z)
	var channel := 1.0 - smoothstep(0.15 * width, width, bank)
	return channel * smoothstep(-34.0, -82.0, z) * lerpf(8.0, 14.0, smoothstep(-92.0, -260.0, z))


func terrain_height(x: float, z: float) -> float:
	# Natural karst limestone micro-undulation & terraced strata ledges.
	var n1 := sin(x * 0.035 + 0.4) * cos(z * 0.032 - 0.6)
	var n2 := sin(x * 0.088 - z * 0.072 + 1.3) * 0.42
	# Preserve the benches under the villa's planted retaining walls.
	var exposed := smoothstep(12.0, 42.0, absf(z))
	var shore := _erosion.get_noise_2d(x * 0.45, z * 0.65) * exposed
	var strata_step := sin((x * 0.06 + z * 0.05) * 2.5) * 0.85

	# 1. Base seabed depth profile: slopes from luminous shallow turquoise cove (-22m) into deep Aegean (-38m).
	var deep_sea_t := smoothstep(-165.0, -310.0, z)
	var shelf := OCEAN_LEVEL - 2.7 + 1.9 * shore + 0.55 * n1
	var seabed_y := lerpf(shelf - _channel_depth(x, z), OCEAN_LEVEL - 18.0, deep_sea_t)

	# 2. Villa coastal mountain perch & plunging north cliff drop (20 m above sea level!).
	# South of Z = -10.2 the mountain terrace holds the villa foundation (~ -5.8m) and rises organically
	# into terraced Mediterranean hillsides flanking & behind the villa (Z > +10, |X| > 22).
	var perch_north_drop := 1.0 - smoothstep(-10.5, -52.0, z)
	var perch_span_x := 1.0 - smoothstep(42.0, 98.0, absf(x + 5.0))
	var south_hill := smoothstep(8.0, 86.0, z) * (15.0 + 5.5 * n1 + 2.2 * n2)
	var perch_y := -5.8 + south_hill + 2.2 * n1 + 1.0 * n2 + strata_step * 0.40
	var h := lerpf(seabed_y, perch_y, clampf(perch_north_drop * (0.35 + 0.65 * perch_span_x), 0.0, 1.0))

	# 3. Dramatic West Karst Headland (towering 38-50 m above ocean = Y +18..+30 m!).
	var west_f := _west_headland_factor(x + 12.0 * shore, z)
	if west_f > 0.001:
		var tip_taper := 1.0 - 0.56 * smoothstep(-125.0, -268.0, z)
		var west_crest := (19.0 + 9.0 * smoothstep(-34.0, -92.0, x) + 4.0 * n1 + 2.0 * n2) * tip_taper
		var cliff_profile := pow(maxf(west_f, 1e-6), 0.56)
		var west_y := lerpf(seabed_y, west_crest, cliff_profile)
		h = maxf(h, west_y)

	# 4. East Flanking Hillside & Karst Headland (terraced slope outside Sea Terrace, sweeping open to east sea!).
	var east_f := _east_headland_factor(x + 14.0 * shore, z)
	if east_f > 0.001:
		var tip_taper := 1.0 - 0.72 * smoothstep(-58.0, -162.0, z)
		var east_crest := (5.8 + 8.0 * smoothstep(32.0, 94.0, x) + 2.6 * n1 + 1.3 * n2) * tip_taper
		var cliff_profile := pow(maxf(east_f, 1e-6), 0.68)
		var east_y := lerpf(seabed_y, east_crest, cliff_profile)
		h = maxf(h, east_y)

	# Keep the sea corridor clear even where a spur projects into the bay.
	h = lerpf(h, _weathered_height(x, z, h), 0.18 + 0.82 * exposed)
	var headland := smoothstep(17.0, 24.0, absf(x))
	h = lerpf(minf(h, seabed_y), h, maxf(headland, perch_north_drop))

	# Strictly flatten villa foundation pad below CLEARANCE_BOX bottom (Y = -5.5m).
	var dx := maxf(maxf(-30.5 - x, x - 18.2), 0.0)
	var dz := maxf(maxf(-10.2 - z, z - 7.0), 0.0)
	var pad_dist := sqrt(dx * dx + dz * dz)
	var pad_mask := 1.0 - smoothstep(0.6, 6.8, pad_dist)
	var pad_y := -5.85 + 0.06 * sin(x * 0.14) * cos(z * 0.18)
	h = lerpf(h, minf(h, pad_y), pad_mask)

	# Hard safety clamp inside villa clearance footprint + 1.5m margin so triangle interpolation
	# can NEVER poke above Y = -5.5m inside CLEARANCE_BOX!
	if dx <= 1.5 and dz <= 1.5:
		h = minf(h, -5.75)
	return h


func _build_coastal_terrain() -> void:
	# Spend vertices along the near cliffs. Stretch the grid beyond the
	# headlands, where it lies behind the ridges or under deep water.
	var grid_x := 240
	var grid_z := 240
	for ix: int in grid_x + 1:
		var u := 2.0 * ix / grid_x - 1.0
		_grid_x.append(-10.0 + 84.0 * u + 136.0 * pow(u, 7.0))

	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	for iz: int in grid_z + 1:
		# 180 rows north of the villa, 60 south. Match spacing at z = 0.
		var north := iz < 180
		var v := (iz - 180.0) / (180.0 if north else 60.0)
		var z := (150.0 * v + 170.0 * v * v * v) if north else (50.0 * v + 60.0 * v * v * v)
		_grid_z.append(z)
		for ix: int in grid_x + 1:
			var x := _grid_x[ix]
			var y := terrain_height(x, z)
			_heights.append(y)
			st.set_color(Color(1.0, 0.5, 0.0, 1.0))
			st.add_vertex(Vector3(x, y, z))

	var stride := grid_x + 1
	for iz: int in grid_z:
		for ix: int in grid_x:
			var a := iz * stride + ix
			var b := a + 1
			var c := a + stride
			var d := c + 1
			st.add_index(a)
			st.add_index(b)
			st.add_index(d)
			st.add_index(a)
			st.add_index(d)
			st.add_index(c)

	st.generate_normals()
	var mesh := st.commit()
	mesh.surface_set_material(0, _terrain_mat)

	var mi := MeshInstance3D.new()
	mi.name = "CoastalTerrain"
	mi.mesh = mesh
	mi.layers = COASTAL_LAYER
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	mi.gi_mode = GeometryInstance3D.GI_MODE_STATIC
	add_child(mi)


# The diagonal runs from the first corner to the opposite one. Interpolate
# on that triangle instead of resampling noise between the mesh vertices.
func _ground_height(x: float, z: float) -> float:
	var ix := clampi(_grid_x.bsearch(x) - 1, 0, _grid_x.size() - 2)
	var iz := clampi(_grid_z.bsearch(z) - 1, 0, _grid_z.size() - 2)
	var u := inverse_lerp(_grid_x[ix], _grid_x[ix + 1], x)
	var v := inverse_lerp(_grid_z[iz], _grid_z[iz + 1], z)
	var stride := _grid_x.size()
	var a := iz * stride + ix
	var d := a + stride + 1
	var corner := a + 1 if u > v else a + stride
	return _heights[a] * (1.0 - maxf(u, v)) + _heights[corner] * absf(u - v) + _heights[d] * minf(u, v)


func _build_mediterranean_sea() -> void:
	# Sweeping high-res cove-to-horizon Mediterranean ocean surface at OCEAN_LEVEL (-20.0 m).
	# Non-uniform grid concentrates fine vertices in the turquoise cove (Z = -24..-260)
	# while stretching cleanly all the way out to the horizon (Z = -1400, X = -1400..+1400)!
	var nx := 136
	var nz := 136

	var xs := PackedFloat32Array()
	xs.resize(nx + 1)
	for ix: int in nx + 1:
		var u := (float(ix) / float(nx)) * 2.0 - 1.0  # -1..+1
		# High density inside cove |X| < 140m, smooth cubic stretch to +/-1400m
		xs[ix] = signf(u) * (150.0 * absf(u) + 1250.0 * pow(maxf(absf(u), 1e-6), 3.0))

	var zs := PackedFloat32Array()
	zs.resize(nz + 1)
	for iz: int in nz + 1:
		var v := float(iz) / float(nz)  # 0 at horizon (-1400), 1 at near shore (+25)
		var inv := 1.0 - v
		zs[iz] = 25.0 - (210.0 * inv + 1215.0 * pow(maxf(inv, 1e-6), 2.8))

	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	for iz: int in nz + 1:
		var z := zs[iz]
		for ix: int in nx + 1:
			var x := xs[ix]
			var on_grid := x >= _grid_x[0] and x <= _grid_x[-1] and z >= _grid_z[0]
			var bed_y := _ground_height(x, z) if on_grid else OCEAN_LEVEL - 22.0
			var raw_depth := OCEAN_LEVEL - bed_y
			# Normalize depth over 13.5m so shallow cove (0..4.5m) glows crystal-clear turquoise/aquamarine
			# and open Aegean (>12m) reads deep sapphire-cobalt!
			var norm_depth := clampf(raw_depth / 13.5, 0.0, 1.0)
			# Extra surf foam cue near steep cliff bases & sea-stack islets!
			var near_west_stack := exp(-pow((x + 34.0) / 14.0, 2.0) - pow((z + 245.0) / 16.0, 2.0))
			var near_east_stack := exp(-pow((x - 52.0) / 12.0, 2.0) - pow((z + 150.0) / 14.0, 2.0))
			var cliff_foam := clampf(maxf(1.0 - smoothstep(0.0, 3.2, raw_depth), maxf(near_west_stack, near_east_stack)), 0.0, 1.0)
			st.set_normal(Vector3.UP)
			st.set_uv(Vector2(x * 0.02, z * 0.02))
			st.set_color(Color(norm_depth, cliff_foam, 0.0, 1.0))
			st.add_vertex(Vector3(x, OCEAN_LEVEL, z))

	var stride := nx + 1
	for iz: int in nz:
		for ix: int in nx:
			var a := iz * stride + ix
			var b := a + 1
			var c := a + stride
			var d := c + 1
			st.add_index(a)
			st.add_index(b)
			st.add_index(d)
			st.add_index(a)
			st.add_index(d)
			st.add_index(c)

	var mesh := st.commit()
	mesh.surface_set_material(0, _sea_mat)

	var mi := MeshInstance3D.new()
	mi.name = "OceanSurface"
	mi.mesh = mesh
	mi.layers = COASTAL_LAYER
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	add_child(mi)


# ---------------------------------------------------------------------------
# Distant Offshore Mediterranean Mountain Islands (Z = -420..-1200)
# ---------------------------------------------------------------------------

func _build_distant_islands() -> void:
	# Soft hazy terraced Mediterranean islands & distant headlands framing the left-to-center-left
	# horizon (matching the day concept!) plus a subtle faint far-eastern island ridge, leaving
	# the central-right open Aegean horizon clean and expansive!
	var noise := FastNoiseLite.new()
	noise.seed = 628319
	noise.frequency = 0.0085
	noise.fractal_type = FastNoiseLite.FRACTAL_RIDGED
	noise.fractal_octaves = 5

	var island_specs := [
		# [name, center_x, center_z, half_w, half_d, max_height_above_sea, yaw]
		# Soft hazy Mediterranean mountain island chain curving off behind the west headland (left-center horizon!)
		["DistantIslandWest", -290.0, -680.0, 310.0, 145.0, 64.0, 0.14],
		["DistantIslandMidLeft", -115.0, -900.0, 220.0, 110.0, 48.0, -0.06],
		["DistantIslandFarEast", 640.0, -1040.0, 250.0, 115.0, 46.0, -0.18],
	]

	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var base_v := 0

	for spec: Array in island_specs:
		var cx: float = spec[1]
		var cz: float = spec[2]
		var hw: float = spec[3]
		var hd: float = spec[4]
		var max_h: float = spec[5]
		var yaw: float = spec[6]
		var cy := cos(yaw)
		var sy := sin(yaw)

		var gx := 44
		var gz := 20
		for iz: int in gz + 1:
			var vz := (float(iz) / float(gz)) * 2.0 - 1.0
			for ix: int in gx + 1:
				var vx := (float(ix) / float(gx)) * 2.0 - 1.0
				var lx := vx * hw
				var lz := vz * hd
				var wx := cx + lx * cy - lz * sy
				var wz := cz + lx * sy + lz * cy
				var r := sqrt(vx * vx + vz * vz)
				var mask := pow(maxf(1.0 - smoothstep(0.10, 1.0, r), 1e-6), 1.65)
				var ridge := 0.68 + 0.32 * absf(noise.get_noise_2d(wx * 0.55, wz * 0.55))
				var twin_peaks := 0.78 + 0.22 * sin(vx * PI * 1.4 + 0.6)
				var elev := OCEAN_LEVEL - 4.0 + max_h * mask * ridge * twin_peaks
				st.set_uv(Vector2(wx * 0.01, wz * 0.01))
				st.set_color(Color(1.0, 0.5, 0.0, 1.0))
				st.add_vertex(Vector3(wx, elev, wz))

		var stride := gx + 1
		for iz: int in gz:
			for ix: int in gx:
				var a := base_v + iz * stride + ix
				var b := a + 1
				var c := a + stride
				var d := c + 1
				st.add_index(a)
				st.add_index(b)
				st.add_index(d)
				st.add_index(a)
				st.add_index(d)
				st.add_index(c)
		base_v += (gx + 1) * (gz + 1)

	st.generate_normals()
	var mesh := st.commit()
	mesh.surface_set_material(0, _island_mat)

	var mi := MeshInstance3D.new()
	mi.name = "DistantIslands"
	mi.mesh = mesh
	mi.layers = COASTAL_LAYER
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	add_child(mi)


# ---------------------------------------------------------------------------
# Transform AABB helper, clearance & vista guards, spatial octant batching
# ---------------------------------------------------------------------------

func _transformed_aabb(local_aabb: AABB, xform: Transform3D, pad := 0.0) -> AABB:
	var p := local_aabb.position
	var s := local_aabb.size
	var corners: Array[Vector3] = [
		Vector3(p.x, p.y, p.z),
		Vector3(p.x + s.x, p.y, p.z),
		Vector3(p.x, p.y + s.y, p.z),
		Vector3(p.x + s.x, p.y + s.y, p.z),
		Vector3(p.x, p.y, p.z + s.z),
		Vector3(p.x + s.x, p.y, p.z + s.z),
		Vector3(p.x, p.y + s.y, p.z + s.z),
		Vector3(p.x + s.x, p.y + s.y, p.z + s.z),
	]
	var first: Vector3 = xform * corners[0]
	var box := AABB(first, Vector3.ZERO)
	for i: int in range(1, 8):
		box = box.expand(xform * corners[i])
	if pad > 0.0:
		box = box.grow(pad)
	return box


func _is_clear(world_aabb: AABB) -> bool:
	if world_aabb.intersects(CLEARANCE_BOX.grow(CLEARANCE_MARGIN)):
		return false
	if world_aabb.intersects(VISTA_CORRIDOR):
		return false
	return true


func _try_add(
	kind: String,
	xform: Transform3D,
	out_frames: Array[Transform3D],
	out_traits: PackedColorArray,
	traits: Color,
	pad := 0.20,
) -> bool:
	if not _kit_aabbs.has(kind):
		return false
	var world_aabb := _transformed_aabb(_kit_aabbs[kind], xform, pad)
	if not _is_clear(world_aabb):
		return false
	out_frames.append(xform)
	out_traits.append(traits)
	_placed_bounds.append({"kind": kind, "aabb": world_aabb})
	return true


func _make_xform(pos: Vector3, yaw: float, scale_vec: Vector3, pitch := 0.0, roll := 0.0) -> Transform3D:
	var basis := Basis.from_euler(Vector3(pitch, yaw, roll))
	return Transform3D(basis.scaled_local(scale_vec), pos)


func _commit_batch(
	label: String,
	kind: String,
	frames: Array[Transform3D],
	traits: PackedColorArray,
	cast_shadows := true,
	low_detail_hide := false,
) -> void:
	if frames.is_empty() or not _kit_meshes.has(kind):
		return
	var shadow_mode := GeometryInstance3D.SHADOW_CASTING_SETTING_ON if cast_shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var gi := GeometryInstance3D.GI_MODE_STATIC if kind in [
		"KarstCliffOutcrop", "LimestoneSeaStack", "LimestoneBoulderA", "TerraceWallRock", "DryStoneWall"
	] else GeometryInstance3D.GI_MODE_DISABLED

	if frames.size() < 8:
		_add_multimesh(label, _kit_meshes[kind], frames, traits, shadow_mode, gi, low_detail_hide)
		return

	var split_rings := kind in ["ItalianCypressTall", "ItalianCypressSlim", "StonePineUmbrella"]
	var bucket_count := 16 if split_rings else 8
	var sector_frames: Array[Array] = []
	var sector_traits: Array[PackedColorArray] = []
	for _s in bucket_count:
		sector_frames.append([])
		sector_traits.append(PackedColorArray())

	for i: int in frames.size():
		var origin := frames[i].origin
		var dx := origin.x + 6.0
		var dz := origin.z
		var angle := atan2(dz, dx)
		var sector := clampi(floori((angle + PI) / (TAU / 8.0)), 0, 7)
		if split_rings and dx * dx + dz * dz >= 76.0 * 76.0:
			sector += 8
		sector_frames[sector].append(frames[i])
		sector_traits[sector].append(traits[i])

	var chunk_idx := 0
	for s: int in bucket_count:
		var sf: Array = sector_frames[s]
		if sf.is_empty():
			continue
		var typed_frames: Array[Transform3D] = []
		typed_frames.assign(sf)
		var chunk_label := label if chunk_idx == 0 else "%s_S%d" % [label, chunk_idx]
		_add_multimesh(chunk_label, _kit_meshes[kind], typed_frames, sector_traits[s], shadow_mode, gi, low_detail_hide)
		chunk_idx += 1


func _add_multimesh(
	label: String,
	mesh: ArrayMesh,
	frames: Array[Transform3D],
	traits: PackedColorArray,
	shadow_mode: GeometryInstance3D.ShadowCastingSetting,
	gi: GeometryInstance3D.GIMode,
	low_detail_hide: bool,
) -> void:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.mesh = mesh
	mm.instance_count = frames.size()
	for i: int in frames.size():
		mm.set_instance_transform(i, frames[i])
		mm.set_instance_custom_data(i, traits[i])

	var mmi := MultiMeshInstance3D.new()
	mmi.name = label
	mmi.multimesh = mm
	mmi.layers = COASTAL_LAYER
	mmi.cast_shadow = shadow_mode
	mmi.gi_mode = gi
	add_child(mmi)
	if low_detail_hide:
		_low_detail_nodes.append(mmi)


# ---------------------------------------------------------------------------
# Dramatic 3D Stratified Karst Cliff Outcrops, Sea-Stacks & Shoreline Boulders
# ---------------------------------------------------------------------------

func _add_rockfalls(frames: Array[Transform3D], traits: PackedColorArray) -> void:
	# Rockfalls collect at the foot of a few gullies, with the largest
	# blocks surrounded by progressively smaller fragments.
	for toe: Vector2 in [Vector2(-30, -65), Vector2(-37, -101), Vector2(-33, -160),
			Vector2(36, -58), Vector2(49, -90), Vector2(54, -133)]:
		for i: int in 9:
			var point := toe + Vector2.from_angle(_rng.randf() * TAU) * sqrt(i) * 1.9
			var y := _ground_height(point.x, point.y)
			if y > OCEAN_LEVEL + 4.0:
				continue
			var size := 3.2 / sqrt(i + 1.0)
			var pos := Vector3(point.x, y - 0.22 * size, point.y)
			var xf := _make_xform(pos, _rng.randf() * TAU, Vector3(size, 1.24 * size, size), 0.35)
			_try_add("LimestoneBoulderA", xf, frames, traits, Color.WHITE, 0.12)


func _build_karst_outcrops_and_boulders() -> void:
	var cliff_f: Array[Transform3D] = []
	var cliff_t := PackedColorArray()
	var stack_f: Array[Transform3D] = []
	var stack_t := PackedColorArray()
	var boulder_f: Array[Transform3D] = []
	var boulder_t := PackedColorArray()
	var wall_f: Array[Transform3D] = []
	var wall_t := PackedColorArray()

	# Hero sheer angular karst limestone cliff outcrops deeply embedded into the West & East headlands!
	var cliff_specs := [
		# West monumental sheer fractured cliff wall plunging straight into turquoise cove (out to Z=-258!)
		[Vector3(-44.0, -8.0, -52.0), 0.48, Vector3(1.50, 1.70, 1.20)],
		[Vector3(-52.0, -4.5, -96.0), 1.12, Vector3(1.78, 1.92, 1.38)],
		[Vector3(-54.0, -5.0, -148.0), -0.45, Vector3(1.88, 1.85, 1.44)],
		[Vector3(-48.0, -8.5, -198.0), 0.85, Vector3(1.68, 1.58, 1.32)],
		[Vector3(-39.0, -12.5, -242.0), 1.42, Vector3(1.42, 1.24, 1.18)],
		[Vector3(-68.0, 4.5, -72.0), -0.62, Vector3(1.82, 1.85, 1.48)],
		[Vector3(-72.0, 2.5, -135.0), 0.34, Vector3(1.85, 1.75, 1.45)],
		# Receding East coastal limestone headland cliffs (leaving center-right ocean wide open!)
		[Vector3(46.0, -9.0, -44.0), -0.68, Vector3(1.42, 1.42, 1.18)],
		[Vector3(62.0, -11.0, -84.0), -1.15, Vector3(1.52, 1.38, 1.25)],
		[Vector3(72.0, -14.5, -132.0), -0.55, Vector3(1.34, 1.18, 1.15)],
		[Vector3(78.0, -3.5, -56.0), 0.45, Vector3(1.68, 1.45, 1.32)],
	]
	for spec: Array in cliff_specs:
		var pos: Vector3 = spec[0]
		var yaw: float = spec[1]
		var sc: Vector3 = spec[2]
		_try_add("KarstCliffOutcrop", _make_xform(pos, yaw, sc), cliff_f, cliff_t, Color(0.5, 0.5, 0.0, 1.0), 0.20)

	# Iconic karst limestone sea-stacks & islets rising out of the turquoise water near headland tips!
	var sea_stack_specs := [
		[Vector3(-33.5, OCEAN_LEVEL + 2.2, -252.0), 0.40, Vector3(1.22, 1.30, 1.15)],
		[Vector3(-26.5, OCEAN_LEVEL + 0.5, -266.0), 1.35, Vector3(0.78, 0.74, 0.82)],
		[Vector3(-37.0, OCEAN_LEVEL + 1.4, -205.0), -0.55, Vector3(0.92, 0.96, 0.88)],
		[Vector3(-31.0, OCEAN_LEVEL + 0.2, -145.0), 0.85, Vector3(0.68, 0.60, 0.72)],
		[Vector3(54.0, OCEAN_LEVEL + 1.4, -146.0), -0.82, Vector3(0.95, 1.02, 0.90)],
		[Vector3(62.0, OCEAN_LEVEL + 0.4, -162.0), 2.10, Vector3(0.70, 0.68, 0.74)],
	]
	for spec: Array in sea_stack_specs:
		var pos: Vector3 = spec[0]
		var yaw: float = spec[1]
		var sc: Vector3 = spec[2]
		_try_add("LimestoneSeaStack", _make_xform(pos, yaw, sc), stack_f, stack_t, Color(_rng.randf(), _rng.randf(), 0.0, 1.0), 0.15)

	# Stepped limestone terrace foundation rocks hugging the mountain cliffside around the villa!
	var wall_rock_specs := [
		[Vector3(-34.5, 0.0, -6.0), 0.15, Vector3(1.35, 1.20, 1.25)],
		[Vector3(-35.5, 0.0, 4.5), 0.45, Vector3(1.45, 1.25, 1.30)],
		[Vector3(22.5, 0.0, -5.5), -0.25, Vector3(1.35, 1.18, 1.25)],
		[Vector3(23.5, 0.0, 4.8), -0.55, Vector3(1.40, 1.22, 1.28)],
		[Vector3(-22.0, 0.0, -14.5), 0.30, Vector3(1.25, 1.15, 1.20)],
		[Vector3(21.5, 0.0, -14.2), -0.35, Vector3(1.25, 1.15, 1.20)],
		# Prominent hillside outcrop rocks breaking up East & West slopes outside villa windows
		[Vector3(28.5, 0.0, -11.0), 0.62, Vector3(1.45, 1.15, 1.30)],
		[Vector3(35.0, 0.0, -3.5), -0.45, Vector3(1.65, 1.25, 1.35)],
		[Vector3(32.0, 0.0, 6.5), 1.10, Vector3(1.50, 1.18, 1.25)],
		[Vector3(-40.5, 0.0, -18.0), -0.75, Vector3(1.60, 1.28, 1.38)],
		[Vector3(-42.0, 0.0, -4.0), 0.38, Vector3(1.55, 1.22, 1.30)],
	]
	for spec: Array in wall_rock_specs:
		var pos: Vector3 = spec[0]
		var yaw: float = spec[1]
		var sc: Vector3 = spec[2]
		pos.y = _ground_height(pos.x, pos.z) - 0.45 * sc.y
		_try_add("TerraceWallRock", _make_xform(pos, yaw, sc), wall_f, wall_t, Color(_rng.randf(), _rng.randf(), 0.0, 1.0), 0.15)

	# 1. Dense pale karst limestone scree boulders across visible East & West hillsides (Sea Terrace / Arch Gallery / Cliff Study)!
	for _i: int in 115:
		var east_side := _i < 60
		var x := _rng.randf_range(21.5, 62.0) if east_side else _rng.randf_range(-64.0, -34.0)
		var z := _rng.randf_range(-36.0, 22.0) if east_side else _rng.randf_range(-56.0, 14.0)
		var y := _ground_height(x, z)
		if y < OCEAN_LEVEL + 2.0:
			continue
		var s := _rng.randf_range(0.42, 1.25)
		# Embed deeply (-0.58*s) so boulders seat organically into steep slopes with zero exposed bottoms!
		var pos := Vector3(x, y - 0.58 * s, z)
		var xf := _make_xform(
			pos,
			_rng.randf_range(0.0, TAU),
			Vector3(s * _rng.randf_range(0.85, 1.30), s * _rng.randf_range(0.60, 0.95), s * _rng.randf_range(0.85, 1.25)),
			_rng.randf_range(-0.18, 0.18),
			_rng.randf_range(-0.18, 0.18),
		)
		_try_add("LimestoneBoulderA", xf, boulder_f, boulder_t, Color(_rng.randf(), _rng.randf(), 0.0, 1.0), 0.12)

	# 2. Wider coastal cliff-ledge & shoreline boulders
	for _i: int in 45:
		var ang := _rng.randf_range(0.0, TAU)
		var rad := _rng.randf_range(26.0, 145.0)
		var x := -5.0 + cos(ang) * rad
		var z := -48.0 + sin(ang) * rad
		var y := _ground_height(x, z)
		if y < OCEAN_LEVEL - 0.8:
			continue
		var s := _rng.randf_range(0.75, 1.75)
		var pos := Vector3(x, y - 0.58 * s, z)
		var xf := _make_xform(
			pos,
			_rng.randf_range(0.0, TAU),
			Vector3(s * _rng.randf_range(0.85, 1.22), s * _rng.randf_range(0.70, 1.05), s * _rng.randf_range(0.85, 1.22)),
			_rng.randf_range(-0.14, 0.14),
			_rng.randf_range(-0.14, 0.14),
		)
		_try_add("LimestoneBoulderA", xf, boulder_f, boulder_t, Color(_rng.randf(), _rng.randf(), 0.0, 1.0), 0.15)

	# 3. 3D Submerged Limestone Seabed Boulders clearly visible through crystal-clear shallow turquoise water (< 4.5m)!
	var sub_boulder_f: Array[Transform3D] = []
	var sub_boulder_t := PackedColorArray()
	# Keep submerged boulders on the shallow shelves, away from the channel.
	for _i: int in 110:
		var x := _rng.randf_range(-45.0, 62.0)
		var z := _rng.randf_range(-275.0, -56.0)
		var y := _ground_height(x, z)
		var depth := OCEAN_LEVEL - y
		if depth < 1.55 or depth > 4.45:
			continue
		var s := _rng.randf_range(0.60, 1.45)
		var sy := s * _rng.randf_range(0.45, 0.72)
		if y + 0.85 * sy > OCEAN_LEVEL - 0.75:
			continue
		var pos := Vector3(x, y - 0.22 * sy, z)
		var xf := _make_xform(
			pos,
			_rng.randf_range(0.0, TAU),
			Vector3(s * _rng.randf_range(0.9, 1.35), sy, s * _rng.randf_range(0.9, 1.30)),
			_rng.randf_range(-0.12, 0.12),
			_rng.randf_range(-0.12, 0.12),
		)
		_try_add("LimestoneBoulderA", xf, sub_boulder_f, sub_boulder_t, Color(_rng.randf(), _rng.randf(), 0.0, 1.0), 0.10)

	_add_rockfalls(boulder_f, boulder_t)
	_commit_batch("KarstCliffOutcrops", "KarstCliffOutcrop", cliff_f, cliff_t, true, false)
	_commit_batch("LimestoneSeaStacks", "LimestoneSeaStack", stack_f, stack_t, true, false)
	_commit_batch("TerraceWallRocks", "TerraceWallRock", wall_f, wall_t, true, false)
	_commit_batch("LimestoneBoulders", "LimestoneBoulderA", boulder_f, boulder_t, true, true)
	_commit_batch("SubmergedSeabedBoulders", "LimestoneBoulderA", sub_boulder_f, sub_boulder_t, false, true)


# ---------------------------------------------------------------------------
# Stepped Dry-Stacked Limestone Retaining Walls & Cascading Bougainvillea
# ---------------------------------------------------------------------------

func _build_dry_stone_walls_and_bougainvillea() -> void:
	var wall_f: Array[Transform3D] = []
	var wall_t := PackedColorArray()
	var boug_f: Array[Transform3D] = []
	var boug_t := PackedColorArray()

	# Organic terraced dry-stacked limestone retaining walls stepping across BOTH East & West hillsides
	# visible outside Sea Terrace, Arch Gallery, and Cliff Study!
	# Format: [x, z, yaw_rad, scale_vec, drape_bougainvillea_side (+1 or -1 or 0)]
	# Note: SM_DryStoneWall runs along local X; SM_BougainvilleaCascade cascades toward local +Z (Blender +Y -> Godot -Z!).
	# In glTF/Godot export, Blender +Y maps to Godot -Z, so local -Z is the cascade drop side!
	var terrace_wall_specs := [
		# --- EAST HILLSIDE (outside Sea Terrace: X in +23..+46, Z in -22..+12) ---
		# Lower terrace wall tier hugging the slope closest to Sea Terrace!
		[24.8, -11.5, 1.36, Vector3(1.05, 1.05, 1.05), 1],
		[26.2, -4.4,  1.48, Vector3(1.08, 1.08, 1.05), 1],
		[26.8,  2.8,  1.62, Vector3(1.05, 1.04, 1.05), 1],
		[26.0,  9.8,  1.74, Vector3(1.02, 1.00, 1.05), 0],
		# Middle stepped retaining terrace wall tier rising organically up the East slope!
		[31.8, -15.0, 1.28, Vector3(1.12, 1.15, 1.08), 1],
		[33.8, -7.8,  1.44, Vector3(1.14, 1.18, 1.08), 1],
		[34.6, -0.4,  1.56, Vector3(1.12, 1.14, 1.08), 1],
		[34.0,  7.0,  1.68, Vector3(1.10, 1.10, 1.08), 1],
		# Upper hillside stone wall tier crowning the mid-upper East slope!
		[40.4, -12.2, 1.38, Vector3(1.18, 1.20, 1.10), 1],
		[41.8, -4.2,  1.52, Vector3(1.18, 1.22, 1.10), 0],
		[41.4,  3.8,  1.64, Vector3(1.15, 1.18, 1.10), 1],
		# --- WEST HILLSIDE (outside Arch Gallery & Cliff Study: X in -35..-56, Z in -38..+10) ---
		# Lower west retaining terrace wall tier!
		[-34.8, -26.5, -1.16, Vector3(1.10, 1.15, 1.06), 1],
		[-36.8, -19.2, -1.28, Vector3(1.10, 1.14, 1.06), 1],
		[-38.4, -11.6, -1.42, Vector3(1.10, 1.14, 1.06), 1],
		[-39.2, -3.8,  -1.56, Vector3(1.08, 1.10, 1.06), 1],
		[-38.4,  4.0,  -1.70, Vector3(1.05, 1.06, 1.06), 1],
		# Upper west retaining terrace wall tier stepping along the dramatic karst hillside!
		[-42.5, -34.0, -1.12, Vector3(1.16, 1.24, 1.10), 1],
		[-45.0, -25.8, -1.24, Vector3(1.16, 1.24, 1.10), 1],
		[-46.8, -17.5, -1.36, Vector3(1.18, 1.24, 1.10), 1],
		[-47.8, -9.2,  -1.50, Vector3(1.16, 1.20, 1.10), 1],
		[-47.2, -1.0,  -1.64, Vector3(1.14, 1.16, 1.10), 1],
	]

	for spec: Array in terrace_wall_specs:
		var wx: float = spec[0]
		var wz: float = spec[1]
		var yaw: float = spec[2]
		var sc: Vector3 = spec[3]
		var drape: int = spec[4]
		var wy := _ground_height(wx, wz)
		if wy < OCEAN_LEVEL + 3.0:
			continue
		# Sink wall base solidly (-0.30m) so its 0.65m footing roots deeply into sloped hillsides with zero gaps!
		var wall_pos := Vector3(wx, wy - 0.30, wz)
		var wall_xf := _make_xform(wall_pos, yaw, sc)
		if not _try_add("DryStoneWall", wall_xf, wall_f, wall_t, Color(_rng.randf(), _rng.randf(), 0.0, 1.0), 0.15):
			continue

		# Drape lush cascading bougainvillea over the wall coping facing the villa!
		if drape != 0:
			var inward_yaw := yaw
			# Place 1-2 overlapping cascades along the wall crest so blossoms tumble organically down the stone face
			var offsets := [-1.55, 1.55] if _rng.randf() < 0.72 else [0.15]
			for u_off: float in offsets:
				var along_dir := Vector3(cos(yaw), 0.0, -sin(yaw))
				var bx := wx + along_dir.x * u_off
				var bz := wz + along_dir.z * u_off
				var by := wy - 0.30 + 1.38 * sc.y
				var bs := _rng.randf_range(0.85, 1.24)
				var boug_xf := _make_xform(
					Vector3(bx, by, bz),
					inward_yaw + _rng.randf_range(-0.22, 0.22),
					Vector3(bs, bs * _rng.randf_range(0.90, 1.15), bs),
				)
				_try_add("BougainvilleaCascade", boug_xf, boug_f, boug_t, Color(_rng.randf(), _rng.randf(), 0.0, 1.0), 0.12)

	# Extra hero bougainvillea cascades spilling over flanking terrace cliff ledges visible from Arrival & Sea Terrace!
	var hero_boug_specs := [
		[Vector3(21.2, 0.0, -13.5), 1.05, 1.15],
		[Vector3(22.6, 0.0, -5.2), 1.48, 1.12],
		[Vector3(23.2, 0.0, 4.4), 1.68, 1.05],
		[Vector3(-33.8, 0.0, -13.2), -1.15, 1.18],
		[Vector3(-34.6, 0.0, -5.6), -1.52, 1.14],
		[Vector3(-35.2, 0.0, 4.2), -1.68, 1.08],
		[Vector3(-23.0, 0.0, -15.2), -0.65, 1.10],
	]
	for hspec: Array in hero_boug_specs:
		var p: Vector3 = hspec[0]
		var yaw: float = hspec[1]
		var s: float = hspec[2]
		var ty := _ground_height(p.x, p.z)
		if ty < OCEAN_LEVEL + 3.0:
			continue
		p.y = ty + 0.55
		var xf := _make_xform(p, yaw, Vector3(s, s, s))
		_try_add("BougainvilleaCascade", xf, boug_f, boug_t, Color(_rng.randf(), _rng.randf(), 0.0, 1.0), 0.12)

	_commit_batch("DryStoneWalls", "DryStoneWall", wall_f, wall_t, true, false)
	_commit_batch("BougainvilleaCascades", "BougainvilleaCascade", boug_f, boug_t, true, false)


# ---------------------------------------------------------------------------
# Mediterranean Flora: Italian Cypresses, Umbrella Stone Pines, Maquis & Olive Scrub
# ---------------------------------------------------------------------------

func _add_pine_stands(frames: Array[Transform3D], traits: PackedColorArray) -> void:
	# Fringe the exposed crests with younger pines of uneven height.
	for stand: Vector2 in [Vector2(-45, -42), Vector2(-58, -85), Vector2(-58, -143),
			Vector2(-49, -193), Vector2(49, -41), Vector2(68, -77), Vector2(78, -115)]:
		for i: int in 6:
			var p := stand + Vector2(_rng.randf_range(-4, 4), _rng.randf_range(-10, 10))
			var y := _ground_height(p.x, p.y)
			if y < 0.0:
				continue
			var size := _rng.randf_range(0.34, 0.78)
			var scale_y := size * _rng.randf_range(0.6, 1.2)
			var xf := _make_xform(Vector3(p.x, y - 0.4, p.y), _rng.randf() * TAU, Vector3(size, scale_y, size))
			_try_add("StonePineUmbrella", xf, frames, traits, Color(_rng.randf(), _rng.randf(), 0.0), 0.3)


func _add_scrub_patch(center: Vector2, frames: Array[Transform3D], traits: PackedColorArray) -> void:
	var hue := _rng.randf()
	for i: int in 5:
		var p := center + Vector2.from_angle(_rng.randf() * TAU) * sqrt(i) * 2.0
		var y := _ground_height(p.x, p.y)
		if y < OCEAN_LEVEL + 4.0:
			continue
		var rise := _ground_height(p.x + 0.8, p.y) - _ground_height(p.x - 0.8, p.y)
		if absf(rise) > 2.7:
			continue
		var size := _rng.randf_range(1.25, 2.1) * (1.0 - 0.12 * i)
		var pos := Vector3(p.x, y - 0.16 * size, p.y)
		var xf := _make_xform(pos, _rng.randf() * TAU, Vector3(size, 0.82 * size, size))
		_try_add("MaquisScrub", xf, frames, traits, Color(hue, _rng.randf(), 0.0), 0.12)


func _build_mediterranean_flora() -> void:
	var cyp_tall_f: Array[Transform3D] = []
	var cyp_tall_t := PackedColorArray()
	var cyp_slim_f: Array[Transform3D] = []
	var cyp_slim_t := PackedColorArray()
	var pine_f: Array[Transform3D] = []
	var pine_t := PackedColorArray()
	var olive_f: Array[Transform3D] = []
	var olive_t := PackedColorArray()
	var maquis_f: Array[Transform3D] = []
	var maquis_t := PackedColorArray()

	# 1. Hero foreground framing Italian cypresses & sculpted right-hand Mediterranean umbrella stone pine
	# flanking the infinity terrace outside the open X in [-16..+16] vista corridor (matches BOTH concepts!).
	var hero_trees := [
		# Left foreground sentinel cypresses framing left edge of panoramic window!
		["ItalianCypressTall", Vector3(-18.6, 0.0, -14.8), 0.45, 1.08],
		["ItalianCypressSlim", Vector3(-21.6, 0.0, -18.5), 2.15, 1.12],
		["ItalianCypressTall", Vector3(-25.4, 0.0, -24.0), 4.10, 1.18],
		["StonePineUmbrella", Vector3(-31.0, 0.0, -28.0), 1.25, 1.05],
		# Right foreground sentinel cypresses + iconic sculpted Umbrella Stone Pine framing right edge!
		["ItalianCypressTall", Vector3(18.5, 0.0, -15.2), 1.72, 1.06],
		["ItalianCypressSlim", Vector3(20.8, 0.0, -19.2), 3.65, 0.98],
		["StonePineUmbrella", Vector3(23.8, 0.0, -22.5), -0.78, 1.02],
		["ItalianCypressTall", Vector3(28.5, 0.0, -20.5), 5.10, 1.14],
		# Upper west cliff crest iconic cypress spires & Mediterranean stone pines!
		["ItalianCypressTall", Vector3(-44.0, 0.0, -52.0), 0.92, 1.24],
		["ItalianCypressSlim", Vector3(-48.5, 0.0, -64.0), 2.84, 1.20],
		["StonePineUmbrella", Vector3(-52.0, 0.0, -58.0), 0.42, 1.22],
		["StonePineUmbrella", Vector3(-58.0, 0.0, -96.0), 2.15, 1.26],
		["ItalianCypressTall", Vector3(-54.0, 0.0, -112.0), 3.45, 1.22],
		["StonePineUmbrella", Vector3(-58.0, 0.0, -148.0), 4.20, 1.18],
		["ItalianCypressSlim", Vector3(-52.0, 0.0, -168.0), 1.55, 1.14],
		["StonePineUmbrella", Vector3(-50.0, 0.0, -206.0), 0.85, 1.15],
		# East headland crowning stone pines & cypresses (receded eastward so sea opens!)
		["StonePineUmbrella", Vector3(48.0, 0.0, -46.0), 3.10, 1.12],
		["ItalianCypressTall", Vector3(54.0, 0.0, -62.0), 0.65, 1.16],
		["StonePineUmbrella", Vector3(66.0, 0.0, -88.0), 5.20, 1.10],
	]

	for spec: Array in hero_trees:
		var kind: String = spec[0]
		var pos: Vector3 = spec[1]
		var yaw: float = spec[2]
		var s: float = spec[3]
		var ty := _ground_height(pos.x, pos.z)
		if ty < OCEAN_LEVEL + 4.5:
			continue
		pos.y = ty - 0.65
		var xf := _make_xform(
			pos, yaw, Vector3(s, s * _rng.randf_range(0.96, 1.08), s),
			_rng.randf_range(-0.025, 0.025), _rng.randf_range(-0.025, 0.025),
		)
		var tr := Color(_rng.randf(), _rng.randf(), 0.0, 1.0)
		match kind:
			"ItalianCypressTall":
				_try_add(kind, xf, cyp_tall_f, cyp_tall_t, tr, 0.25)
			"ItalianCypressSlim":
				_try_add(kind, xf, cyp_slim_f, cyp_slim_t, tr, 0.25)
			"StonePineUmbrella":
				_try_add(kind, xf, pine_f, pine_t, tr, 0.30)

	# 2. Lush Mediterranean cliff-top & hillside woods across west headland, east headland, and south slopes!
	for _i: int in 420:
		var ang := _rng.randf_range(0.0, TAU)
		var rad := sqrt(_rng.randf()) * 175.0 + 19.0
		var x := -6.0 + cos(ang) * rad
		var z := -62.0 + sin(ang) * rad
		# The outer slopes are hidden behind the crest from the villa.
		if absf(x) > 108.0 or z > 68.0:
			continue
		var y := _ground_height(x, z)
		# Trees only root on elevated limestone cliff plateaus & hillside terraces (never sheer cliffs or underwater!).
		if y < OCEAN_LEVEL + 10.0:
			continue
		var slope_x := absf(_ground_height(x + 2.5, z) - _ground_height(x - 2.5, z)) / 5.0
		var slope_z := absf(_ground_height(x, z + 2.5) - _ground_height(x, z - 2.5)) / 5.0
		if slope_x > 0.48 or slope_z > 0.48:
			continue
		if absf(x) < 18.0 and z < -9.5 and z > -265.0:
			continue
		# Keep tall trees off the immediate lower terraced stone-wall slopes outside Sea Terrace & Cliff Study
		# so the dry-stone walls, cascading bougainvillea & maquis scrub stay cleanly framed in view!
		if x > 17.5 and x < 39.5 and z > -15.5 and z < 16.0:
			continue
		if x < -29.5 and x > -46.5 and z > -24.0 and z < 16.0:
			continue
		var s := _rng.randf_range(0.82, 1.38)
		var xf := _make_xform(
			Vector3(x, y - 0.58, z),
			_rng.randf_range(0.0, TAU),
			Vector3(s, s * _rng.randf_range(0.90, 1.15), s),
			_rng.randf_range(-0.035, 0.035),
			_rng.randf_range(-0.035, 0.035),
		)
		var tr := Color(_rng.randf(), _rng.randf(), 0.0, 1.0)
		var roll := _rng.randf()
		if roll < 0.34:
			_try_add("ItalianCypressTall", xf, cyp_tall_f, cyp_tall_t, tr, 0.25)
		elif roll < 0.62:
			_try_add("ItalianCypressSlim", xf, cyp_slim_f, cyp_slim_t, tr, 0.25)
		else:
			_try_add("StonePineUmbrella", xf, pine_f, pine_t, tr, 0.30)

	_add_pine_stands(pine_f, pine_t)

	# Scrub also takes root in the narrow cracks above the exposed rock.
	for patch: Vector2 in [Vector2(-38, -47), Vector2(-41, -53), Vector2(-47, -59),
			Vector2(-52, -80), Vector2(-53, -87), Vector2(-49, -119), Vector2(-47, -159),
			Vector2(41, -41), Vector2(48, -52), Vector2(53, -67), Vector2(68, -104)]:
		_add_scrub_patch(patch, maquis_f, maquis_t)

	# Grow maquis in drifts along the ledges, leaving gaps between stands.
	for i: int in 143:
		var east := i % 2 == 0
		var z := _rng.randf_range(-35, 14)
		var x := 34.0 if east else -44.0
		if i >= 52:
			z = _rng.randf_range(-135, -25) if east else _rng.randf_range(-205, -25)
			x = 33.0 - z * 0.36 if east else -43.0 - 13.0 * sin(-z * 0.015)
		_add_scrub_patch(Vector2(x + _rng.randf_range(-11, 11), z), maquis_f, maquis_t)

	# 4. Sun-drenched silvery-sage Coastal Wild Olive Shrubs across visible hillsides & cliff rims!
	for _i: int in 160:
		var x: float
		var z: float
		if _i < 110:
			var east_side := _i < 60
			x = _rng.randf_range(21.5, 62.0) if east_side else _rng.randf_range(-68.0, -32.0)
			z = _rng.randf_range(-42.0, 22.0) if east_side else _rng.randf_range(-64.0, 18.0)
		else:
			var ang := _rng.randf_range(0.0, TAU)
			var rad := _rng.randf_range(18.0, 138.0)
			x = -5.0 + cos(ang) * rad
			z = -46.0 + sin(ang) * rad
		var y := _ground_height(x, z)
		if y < OCEAN_LEVEL + 4.5:
			continue
		var s := _rng.randf_range(0.68, 1.48)
		var xf := _make_xform(
			Vector3(x, y - 0.18, z),
			_rng.randf_range(0.0, TAU),
			Vector3(s, s * _rng.randf_range(0.82, 1.16), s),
			_rng.randf_range(-0.10, 0.10),
			_rng.randf_range(-0.10, 0.10),
		)
		_try_add("CoastalOliveShrub", xf, olive_f, olive_t, Color(_rng.randf(), _rng.randf(), 0.0, 1.0), 0.15)

	_commit_batch("ItalianCypressTallBatch", "ItalianCypressTall", cyp_tall_f, cyp_tall_t, true, false)
	_commit_batch("ItalianCypressSlimBatch", "ItalianCypressSlim", cyp_slim_f, cyp_slim_t, true, false)
	_commit_batch("StonePineUmbrellaBatch", "StonePineUmbrella", pine_f, pine_t, true, false)
	_commit_batch("MaquisScrubBatch", "MaquisScrub", maquis_f, maquis_t, false, false)
	_commit_batch("CoastalOliveShrubBatch", "CoastalOliveShrub", olive_f, olive_t, false, true)


# ---------------------------------------------------------------------------
# Hero Luxury Motor Yacht & Classic Sailboat in the Turquoise Cove
# ---------------------------------------------------------------------------

func _build_hero_vessels() -> void:
	if _kit_meshes.has("LuxuryYacht"):
		var yacht := MeshInstance3D.new()
		yacht.name = "LuxuryYacht"
		yacht.mesh = _kit_meshes["LuxuryYacht"]
		yacht.layers = COASTAL_LAYER
		yacht.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		yacht.gi_mode = GeometryInstance3D.GI_MODE_DYNAMIC
		add_child(yacht)
		_yacht_node = yacht

		# Subtle warm deck spill light on COASTAL_LAYER (active only at dusk/night, zero shadow cost).
		var glow := OmniLight3D.new()
		glow.name = "YachtNightGlow"
		glow.light_color = Color(1.0, 0.72, 0.36)
		glow.light_energy = 0.0
		glow.omni_range = 34.0
		glow.omni_attenuation = 1.6
		glow.shadow_enabled = false
		glow.light_cull_mask = COASTAL_LAYER
		glow.position = Vector3(0.0, 5.8, 0.0)
		yacht.add_child(glow)
		_yacht_night_light = glow

		# Soft cyan-aquamarine downward underwater hull transom LED bounce light illuminating submerged cove seabed at dusk/night!
		var uw_glow := SpotLight3D.new()
		uw_glow.name = "YachtUnderwaterGlow"
		uw_glow.light_color = Color(0.06, 0.88, 1.0)
		uw_glow.light_energy = 0.0
		uw_glow.spot_range = 8.5
		uw_glow.spot_angle = 72.0
		uw_glow.spot_angle_attenuation = 1.4
		uw_glow.spot_attenuation = 1.6
		uw_glow.shadow_enabled = false
		uw_glow.light_cull_mask = COASTAL_LAYER
		uw_glow.position = Vector3(-16.0, -0.4, 0.0)
		uw_glow.rotation_degrees = Vector3(-90.0, 0.0, 0.0)
		yacht.add_child(uw_glow)
		_yacht_underwater_light = uw_glow

	if _kit_meshes.has("Sailboat"):
		var sloop := MeshInstance3D.new()
		sloop.name = "Sailboat"
		sloop.mesh = _kit_meshes["Sailboat"]
		sloop.layers = COASTAL_LAYER
		sloop.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		sloop.gi_mode = GeometryInstance3D.GI_MODE_DYNAMIC
		add_child(sloop)
		_sailboat_node = sloop

	_apply_vessel_bob(0.0, true)


func _apply_vessel_bob(t: float, calm := false) -> void:
	if _yacht_node != null:
		var heave := 0.0 if calm else sin(t * 0.96) * 0.14 + cos(t * 0.58) * 0.06
		var pitch := 0.0 if calm else sin(t * 0.84 + 0.7) * 0.014
		var roll := 0.0 if calm else cos(t * 1.12 + 0.3) * 0.022
		_yacht_node.transform = _make_xform(
			YACHT_BASE_POS + Vector3(0.0, heave, 0.0),
			YACHT_BASE_YAW,
			YACHT_SCALE,
			pitch,
			roll,
		)

	if _sailboat_node != null:
		var heave := 0.0 if calm else sin(t * 1.18 + 1.9) * 0.16 + cos(t * 0.74) * 0.07
		var pitch := 0.0 if calm else sin(t * 1.05 + 2.4) * 0.024
		var roll := 0.0 if calm else cos(t * 1.32 + 1.1) * 0.036
		_sailboat_node.transform = _make_xform(
			SAILBOAT_BASE_POS + Vector3(0.0, heave, 0.0),
			SAILBOAT_BASE_YAW,
			SAILBOAT_SCALE,
			pitch,
			roll,
		)
