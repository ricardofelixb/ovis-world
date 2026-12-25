extends Node3D

# Mirrors District's and Jungle's visibility layer (render layer 6 = bitmask 1 << 5)
# so the main camera and sky probes render the alpine exterior while interior-only
# reflection probes cleanly skip exterior geometry via ~District.DISTRICT_LAYER.
const ALPINE_LAYER := 1 << 5
const LAKE_LEVEL := -2.2

# Cabin clearance box: X in [-31.0, 19.0], Z in [-9.0, 9.0], Y in [-1.0, 13.0].
# Kept 100% free of terrain, boulders, cliffs, trunks, crowns, shrubs, and snowflakes.
const CLEARANCE_BOX := AABB(Vector3(-31.0, -1.0, -9.0), Vector3(50.0, 14.0, 18.0))
const CLEARANCE_MARGIN := 0.35

# Unobstructed central north frozen lake & mountain-peak vista corridor:
# X in [-13.0, 13.0], Z in [-185.0, -9.0]. Zero trees, boulders, or cliffs may enter.
const VISTA_CORRIDOR := AABB(Vector3(-13.0, -6.0, -185.0), Vector3(26.0, 60.0, 176.0))

const KIT_SCENE := preload("res://decor/alpine/alpine_kit.scn")
const SNOW_TERRAIN_SHADER := preload("res://decor/alpine/snow_terrain.gdshader")
const ALPINE_ROCK_SHADER := preload("res://decor/alpine/alpine_rock.gdshader")
const FROZEN_LAKE_SHADER := preload("res://decor/alpine/frozen_lake.gdshader")
const PINE_FOLIAGE_SHADER := preload("res://decor/alpine/pine_foliage.gdshader")
const PINE_STATIC_SHADER := preload("res://decor/alpine/pine_static.gdshader")
const AURORA_SHADER := preload("res://decor/alpine/aurora.gdshader")
const SNOW_FALL_SHADER := preload("res://decor/alpine/snow_fall.gdshader")

var _rng := RandomNumberGenerator.new()
var _kit_meshes: Dictionary[String, ArrayMesh] = {}
var _kit_aabbs: Dictionary[String, AABB] = {}

var _terrain_mat := ShaderMaterial.new()
var _mountain_mat := ShaderMaterial.new()
var _snow_pillow_mat := ShaderMaterial.new()
var _rock_mat := ShaderMaterial.new()
var _lake_mat := ShaderMaterial.new()
var _aurora_mats: Array[ShaderMaterial] = []
var _snowfall_near_mat := ShaderMaterial.new()
var _snowfall_far_mat := ShaderMaterial.new()
var _bark_mat := StandardMaterial3D.new()
var _birch_bark_mat := StandardMaterial3D.new()
var _bark_textured := false
var _birch_textured := false
var _foliage_mats: Dictionary[String, ShaderMaterial] = {}
var _static_foliage_mats: Dictionary[String, ShaderMaterial] = {}

var _low_detail_nodes: Array[Node3D] = []
var _placed_bounds: Array[Dictionary] = []

var _hour := 12.0
var _snow := 0.18
var _daylight := 1.0
var _alpenglow := 0.0
var _sun_dir := Vector3(0.32, 0.45, -0.78).normalized()
var _sun_color := Color(1.0, 0.96, 0.90)
var _fog_color := Color(0.76, 0.84, 0.93)
var _sky_tint := Color(0.54, 0.72, 0.92)
var _reduced_motion := false
var _low_detail := false
var _reflections := true


func _init() -> void:
	_setup_materials()
	_sync_atmosphere()


func _ready() -> void:
	_rng.seed = 419207
	_placed_bounds.clear()
	_low_detail_nodes.clear()
	_load_kit_meshes()
	_build_valley_terrain()
	_build_frozen_lake()
	_build_mountain_massif()
	_build_aurora_curtains()
	_build_cliffs_and_boulders()
	_build_alpine_forest()
	_build_snowfall()
	_apply_detail_visibility()
	_sync_atmosphere()


# ---------------------------------------------------------------------------
# Public API (Jungle-parity + Vinter atmosphere/snow/aurora controls)
# ---------------------------------------------------------------------------

func set_hour(hour: float) -> void:
	_hour = fposmod(hour, 24.0)
	var noon := 12.0 - absf(_hour - 12.0)
	_daylight = smoothstep(4.8, 8.2, noon)
	var sun_elev := lerpf(-0.22, 0.56, _daylight)
	var az := ((_hour - 12.0) / 12.0) * PI * 0.85
	_sun_dir = Vector3(sin(az) * 0.82, maxf(0.06, sun_elev), -cos(az) * 0.56).normalized()
	var dusk := 4.0 * _daylight * (1.0 - _daylight)
	_alpenglow = clampf(dusk * (1.0 - _snow * 0.55), 0.0, 1.0)
	var day_sun := Color(1.0, 0.97, 0.93)
	var golden_sun := Color(1.0, 0.64, 0.42)
	var night_moon := Color(0.55, 0.70, 0.92)
	_sun_color = night_moon.lerp(day_sun.lerp(golden_sun, _alpenglow), _daylight)
	var day_fog := Color(0.76, 0.84, 0.93)
	var dusk_fog := Color(0.72, 0.56, 0.54)
	var night_fog := Color(0.055, 0.095, 0.165)
	_fog_color = night_fog.lerp(day_fog.lerp(dusk_fog, _alpenglow * 0.72), _daylight)
	var day_sky := Color(0.50, 0.70, 0.92)
	var dusk_sky := Color(0.48, 0.44, 0.66)
	var night_sky := Color(0.025, 0.055, 0.115)
	_sky_tint = night_sky.lerp(day_sky.lerp(dusk_sky, _alpenglow * 0.65), _daylight)
	_sync_atmosphere()


func set_snow(amount: float) -> void:
	_snow = clampf(amount, 0.0, 1.0)
	_sync_atmosphere()


func set_atmosphere(
	daylight: float,
	sun_dir: Vector3,
	sun_color: Color = Color(1.0, 0.96, 0.90),
	fog_color: Color = Color(0.76, 0.84, 0.93),
	sky_tint: Color = Color(0.54, 0.72, 0.92),
) -> void:
	_daylight = clampf(daylight, 0.0, 1.0)
	_sun_dir = sun_dir.normalized() if sun_dir.length_squared() > 0.001 else Vector3(0.32, 0.45, -0.78).normalized()
	_sun_color = sun_color
	_fog_color = fog_color
	_sky_tint = sky_tint
	var warmth := clampf((sun_color.r - sun_color.b) * 2.2, 0.0, 1.0)
	var twilight := 4.0 * _daylight * (1.0 - _daylight)
	var low_sun := 1.0 - smoothstep(0.05, 0.36, maxf(_sun_dir.y, 0.0))
	_alpenglow = clampf(maxf(twilight, low_sun * warmth * _daylight) * (1.0 - _snow * 0.45), 0.0, 1.0)
	_sync_atmosphere()


func set_low_detail(low: bool) -> void:
	_low_detail = low
	_apply_detail_visibility()
	_sync_atmosphere()


func set_reflections(on: bool) -> void:
	_reflections = on
	_lake_mat.set_shader_parameter(&"reflections", _reflections)


func set_reduced_motion(reduced: bool) -> void:
	_reduced_motion = reduced
	_sync_atmosphere()


func bind_pbr_textures(
	key: String,
	albedo: Texture2D,
	normal: Texture2D = null,
	ao: Texture2D = null,
	uv_scale: float = 0.0,
) -> void:
	if albedo == null:
		return
	match key:
		"fresh_snow":
			for mat: ShaderMaterial in [_terrain_mat, _mountain_mat, _snow_pillow_mat]:
				mat.set_shader_parameter(&"snow_albedo_tex", albedo)
				if normal != null:
					mat.set_shader_parameter(&"snow_normal_tex", normal)
				if ao != null:
					mat.set_shader_parameter(&"snow_ao_tex", ao)
					mat.set_shader_parameter(&"use_snow_ao", true)
				else:
					mat.set_shader_parameter(&"use_snow_ao", false)
				if uv_scale > 0.001:
					mat.set_shader_parameter(&"snow_uv_scale", uv_scale)
				mat.set_shader_parameter(&"use_snow_textures", true)
			_rock_mat.set_shader_parameter(&"snow_albedo_tex", albedo)
			if normal != null:
				_rock_mat.set_shader_parameter(&"snow_normal_tex", normal)
			if uv_scale > 0.001:
				_rock_mat.set_shader_parameter(&"snow_uv_scale", uv_scale)
			_rock_mat.set_shader_parameter(&"use_snow_textures", true)
		"alpine_stone":
			for mat: ShaderMaterial in [_rock_mat, _terrain_mat, _mountain_mat]:
				mat.set_shader_parameter(&"rock_albedo_tex", albedo)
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
			_apply_standard_pbr(_bark_mat, albedo, normal, ao, uv_scale)
			_sync_atmosphere()
		"birch_bark":
			_birch_textured = true
			_apply_standard_pbr(_birch_bark_mat, albedo, normal, ao, uv_scale)
			_sync_atmosphere()
		_:
			if _foliage_mats.has(key):
				var fmat: ShaderMaterial = _foliage_mats[key]
				fmat.set_shader_parameter(&"albedo_tex", albedo)
				if normal != null:
					fmat.set_shader_parameter(&"normal_tex", normal)
				fmat.set_shader_parameter(&"use_textures", true)
			if _static_foliage_mats.has(key):
				var smat: ShaderMaterial = _static_foliage_mats[key]
				smat.set_shader_parameter(&"albedo_tex", albedo)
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
	_terrain_mat.shader = SNOW_TERRAIN_SHADER
	_terrain_mat.set_shader_parameter(&"surface_mode", 0)
	_terrain_mat.set_shader_parameter(&"lake_level", LAKE_LEVEL)
	_terrain_mat.set_shader_parameter(&"sway_strength", 0.0)

	_mountain_mat.shader = SNOW_TERRAIN_SHADER
	_mountain_mat.set_shader_parameter(&"surface_mode", 1)
	_mountain_mat.set_shader_parameter(&"lake_level", LAKE_LEVEL)
	_mountain_mat.set_shader_parameter(&"sway_strength", 0.0)

	_snow_pillow_mat.shader = SNOW_TERRAIN_SHADER
	_snow_pillow_mat.set_shader_parameter(&"surface_mode", 2)
	_snow_pillow_mat.set_shader_parameter(&"lake_level", LAKE_LEVEL)
	_snow_pillow_mat.set_shader_parameter(&"sway_strength", 0.09)

	_rock_mat.shader = ALPINE_ROCK_SHADER
	_rock_mat.set_shader_parameter(&"lake_level", LAKE_LEVEL)

	_lake_mat.shader = FROZEN_LAKE_SHADER
	_lake_mat.set_shader_parameter(&"lake_level", LAKE_LEVEL)
	_lake_mat.set_shader_parameter(&"reflections", _reflections)

	_snowfall_near_mat.shader = SNOW_FALL_SHADER
	_snowfall_near_mat.set_shader_parameter(&"fall_height", 22.0)
	_snowfall_near_mat.set_shader_parameter(&"fall_speed", 1.55)

	_snowfall_far_mat.shader = SNOW_FALL_SHADER
	_snowfall_far_mat.set_shader_parameter(&"fall_height", 30.0)
	_snowfall_far_mat.set_shader_parameter(&"fall_speed", 1.20)

	_bark_mat.albedo_color = Color("362a21")
	_bark_mat.roughness = 0.90
	_bark_mat.metallic_specular = 0.28

	_birch_bark_mat.albedo_color = Color("dedbd4")
	_birch_bark_mat.roughness = 0.78
	_birch_bark_mat.metallic_specular = 0.34

	var foliage_specs := {
		"pine_needles": {
			"base": Color("06160a"),
			"tip": Color("112a16"),
			"sss": Color("1a3c1d"),
			"rough": 0.64,
			"sway": 0.09,
			"density": 32.0,
			"is_twig": false,
		},
		"juniper_needles": {
			"base": Color("0e241b"),
			"tip": Color("1f3f30"),
			"sss": Color("2a523d"),
			"rough": 0.62,
			"sway": 0.06,
			"density": 30.0,
			"is_twig": false,
		},
		"frost_twigs": {
			"base": Color("3d3733"),
			"tip": Color("6e6a66"),
			"sss": Color("5d5956"),
			"rough": 0.72,
			"sway": 0.13,
			"density": 18.0,
			"is_twig": true,
		},
		"indoor_needles": {
			"base": Color("0f2b15"),
			"tip": Color("265226"),
			"sss": Color("386b2e"),
			"rough": 0.50,
			"sway": 0.0,
			"density": 28.0,
			"is_twig": false,
		},
	}

	for key: String in foliage_specs.keys():
		var spec: Dictionary = foliage_specs[key]
		var base_c: Color = spec["base"]
		var tip_c: Color = spec["tip"]
		var sss_c: Color = spec["sss"]
		var rough: float = spec["rough"]
		var sway: float = spec["sway"]
		var density: float = spec["density"]
		var is_twig: bool = spec["is_twig"]

		var mat := ShaderMaterial.new()
		mat.shader = PINE_FOLIAGE_SHADER
		mat.set_shader_parameter(&"base_tint", Vector3(base_c.r, base_c.g, base_c.b))
		mat.set_shader_parameter(&"tip_tint", Vector3(tip_c.r, tip_c.g, tip_c.b))
		mat.set_shader_parameter(&"backlight_tint", Vector3(sss_c.r, sss_c.g, sss_c.b))
		mat.set_shader_parameter(&"base_roughness", rough)
		mat.set_shader_parameter(&"sway_strength", sway)
		mat.set_shader_parameter(&"needle_density", density)
		mat.set_shader_parameter(&"is_twig", is_twig)
		_foliage_mats[key] = mat

		# Static non-TIME twin for sheltered indoor planters (preserves Forward+ interior shadow caches).
		var smat := ShaderMaterial.new()
		smat.shader = PINE_STATIC_SHADER
		smat.set_shader_parameter(&"base_tint", Vector3(base_c.r, base_c.g, base_c.b))
		smat.set_shader_parameter(&"tip_tint", Vector3(tip_c.r, tip_c.g, tip_c.b))
		smat.set_shader_parameter(&"backlight_tint", Vector3(sss_c.r, sss_c.g, sss_c.b))
		smat.set_shader_parameter(&"base_roughness", rough)
		smat.set_shader_parameter(&"needle_density", density)
		_static_foliage_mats[key] = smat


func _sync_atmosphere() -> void:
	var sun_v := Vector3(_sun_color.r, _sun_color.g, _sun_color.b)
	var fog_v := Vector3(_fog_color.r, _fog_color.g, _fog_color.b)
	var sky_v := Vector3(_sky_tint.r, _sky_tint.g, _sky_tint.b)

	for smat: ShaderMaterial in [_terrain_mat, _mountain_mat, _snow_pillow_mat]:
		smat.set_shader_parameter(&"snow_amount", _snow)
		smat.set_shader_parameter(&"daylight", _daylight)
		smat.set_shader_parameter(&"alpenglow", _alpenglow)
		smat.set_shader_parameter(&"sun_direction", _sun_dir)
		smat.set_shader_parameter(&"sun_color", sun_v)
		smat.set_shader_parameter(&"fog_color", fog_v)
		smat.set_shader_parameter(&"sky_tint", sky_v)
		smat.set_shader_parameter(&"still", _reduced_motion)
		smat.set_shader_parameter(&"low_detail", _low_detail)

	_rock_mat.set_shader_parameter(&"snow_amount", _snow)
	_rock_mat.set_shader_parameter(&"daylight", _daylight)
	_rock_mat.set_shader_parameter(&"alpenglow", _alpenglow)
	_rock_mat.set_shader_parameter(&"sun_color", sun_v)
	_rock_mat.set_shader_parameter(&"fog_color", fog_v)
	_rock_mat.set_shader_parameter(&"low_detail", _low_detail)

	_lake_mat.set_shader_parameter(&"hour", _hour)
	_lake_mat.set_shader_parameter(&"snow_amount", _snow)
	_lake_mat.set_shader_parameter(&"daylight", _daylight)
	_lake_mat.set_shader_parameter(&"alpenglow", _alpenglow)
	_lake_mat.set_shader_parameter(&"sun_direction", _sun_dir)
	_lake_mat.set_shader_parameter(&"sun_color", sun_v)
	_lake_mat.set_shader_parameter(&"fog_color", fog_v)
	_lake_mat.set_shader_parameter(&"sky_tint", sky_v)
	_lake_mat.set_shader_parameter(&"still", _reduced_motion)
	_lake_mat.set_shader_parameter(&"low_detail", _low_detail)
	_lake_mat.set_shader_parameter(&"reflections", _reflections)

	for amat: ShaderMaterial in _aurora_mats:
		amat.set_shader_parameter(&"daylight", _daylight)
		amat.set_shader_parameter(&"snow_amount", _snow)
		amat.set_shader_parameter(&"still", _reduced_motion)
		amat.set_shader_parameter(&"low_detail", _low_detail)

	for sfmat: ShaderMaterial in [_snowfall_near_mat, _snowfall_far_mat]:
		sfmat.set_shader_parameter(&"snow_amount", _snow)
		sfmat.set_shader_parameter(&"daylight", _daylight)
		sfmat.set_shader_parameter(&"alpenglow", _alpenglow)
		sfmat.set_shader_parameter(&"sun_color", sun_v)
		sfmat.set_shader_parameter(&"sky_tint", sky_v)
		sfmat.set_shader_parameter(&"still", _reduced_motion)

	for key: String in _foliage_mats.keys():
		var fmat: ShaderMaterial = _foliage_mats[key]
		fmat.set_shader_parameter(&"snow_amount", _snow)
		fmat.set_shader_parameter(&"daylight", _daylight)
		fmat.set_shader_parameter(&"alpenglow", _alpenglow)
		fmat.set_shader_parameter(&"sun_color", sun_v)
		fmat.set_shader_parameter(&"fog_color", fog_v)
		fmat.set_shader_parameter(&"still", _reduced_motion)
		fmat.set_shader_parameter(&"low_detail", _low_detail)

		var static_mat: ShaderMaterial = _static_foliage_mats[key]
		static_mat.set_shader_parameter(&"daylight", _daylight)
		static_mat.set_shader_parameter(&"alpenglow", _alpenglow)
		static_mat.set_shader_parameter(&"sun_color", sun_v)
		static_mat.set_shader_parameter(&"low_detail", _low_detail)

	# Modulate textured bark from Color.WHITE so scanned PBR albedo is never double-darkened.
	if _bark_textured:
		_bark_mat.albedo_color = Color.WHITE.lerp(Color(0.86, 0.90, 0.96), _snow * 0.22)
		_bark_mat.roughness = 1.0
	else:
		_bark_mat.albedo_color = Color("362a21").lerp(Color("4e4947"), _snow * 0.25)
		_bark_mat.roughness = 0.90

	if _birch_textured:
		_birch_bark_mat.albedo_color = Color.WHITE
		_birch_bark_mat.roughness = 1.0
	else:
		_birch_bark_mat.albedo_color = Color("dedbd4")
		_birch_bark_mat.roughness = 0.78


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
			var mat_name := orig.resource_name if orig != null else "alpine_stone"
			copy.surface_set_material(s, _material_for_key(mat_name))
		_kit_meshes[label] = copy
		_kit_aabbs[label] = copy.get_aabb()
	kit_root.free()


func _material_for_key(key: String) -> Material:
	match key:
		"alpine_stone":
			return _rock_mat
		"fresh_snow":
			return _snow_pillow_mat
		"bark":
			return _bark_mat
		"birch_bark":
			return _birch_bark_mat
		_:
			if _foliage_mats.has(key):
				return _foliage_mats[key]
			return _rock_mat


# ---------------------------------------------------------------------------
# Analytic alpine glacial valley & lake basin heightfield
# ---------------------------------------------------------------------------

func _lake_basin_factor(x: float, z: float) -> float:
	# Expansive organic glacial lake spanning Z in [-185..-12], X roughly [-60..+56],
	# widening smoothly across the central north vista and curving around alpine coves.
	var cx := -1.5 + 8.5 * sin((z + 96.0) * 0.025)
	var cz := -98.0
	var rx := 52.0 + 10.5 * cos((z + 82.0) * 0.044) + 5.0 * sin(z * 0.085)
	var rz := 86.0 + 5.5 * sin(x * 0.05)
	var dx := (x - cx) / maxf(rx, 8.0)
	var dz := (z - cz) / maxf(rz, 8.0)
	var radial := sqrt(dx * dx + dz * dz)
	# Subtle shoreline coves & headlands along east and west edges.
	var cove := 0.08 * sin(atan2(dz, dx) * 5.0 + 0.7) + 0.045 * cos(atan2(dz, dx) * 9.0 - 1.1)
	return 1.0 - smoothstep(0.66, 1.05, radial + cove)


func terrain_height(x: float, z: float) -> float:
	# Gentle snow-blanketed alpine valley floor undulations.
	var n1 := sin(x * 0.028 + 0.5) * cos(z * 0.030 - 0.4)
	var n2 := sin(x * 0.075 - z * 0.064 + 1.4) * 0.38
	var n3 := cos(x * 0.16 + z * 0.14 - 0.6) * 0.12
	var hills := -0.45 + 1.15 * n1 + 0.62 * n2 + 0.22 * n3

	# Smoothly rising alpine valley rim around the outer meadow toward the distant mountain massif.
	var radial := Vector2(x + 2.0, z + 56.0).length()
	var valley_rim := smoothstep(108.0, 224.0, radial) * (9.5 + 3.4 * sin(atan2(z + 56.0, x + 2.0) * 3.0 + 0.8))
	# Low gentle forested northern shoreline rising softly into the mountain foothills,
	# staying low across the central U-shaped glacial valley floor so peaks & sky breathe!
	var center_valley := exp(-pow(x / 46.0, 2.0))
	var north_foothill := smoothstep(-184.0, -230.0, z) * (7.5 - 5.2 * center_valley + 2.2 * sin(x * 0.045 + 0.4))
	var h := hills + valley_rim * (1.0 - 0.58 * center_valley * smoothstep(-120.0, -210.0, z)) + north_foothill

	# Subtle low snowdrifts along the outer left/right lake edges (keeping the foreground panoramic view wide open!).
	var left_drift := exp(-pow((x + 30.0) / 14.0, 2.0) - pow((z + 24.0) / 11.0, 2.0)) * 0.78
	var right_drift := exp(-pow((x - 29.0) / 14.0, 2.0) - pow((z + 24.0) / 11.0, 2.0)) * 0.74
	h += left_drift + right_drift

	# Carve the expansive frozen glacial lake basin smoothly below LAKE_LEVEL (-2.2m).
	var lake_t := _lake_basin_factor(x, z)
	var basin_y := -5.4 + 2.8 * (1.0 - lake_t)
	h = lerpf(h, basin_y, smoothstep(0.0, 0.76, lake_t))

	# Keep the entire near-shoreline apron (Z in [-24..-9]) a wide, gentle snow terrace sloping cleanly to the ice!
	var near_apron := exp(-pow((z + 13.5) / 7.8, 2.0)) * (1.0 - smoothstep(18.0, 40.0, absf(x)))
	h = lerpf(h, -1.68 - 0.54 * smoothstep(-11.0, -19.0, z), near_apron * 0.74)

	# Strictly flatten the cabin terrace pad below CLEARANCE_BOX bottom (Y = -1.0m).
	var dx := maxf(maxf(-31.0 - x, x - 19.0), 0.0)
	var dz := maxf(maxf(-9.0 - z, z - 9.0), 0.0)
	var pad_dist := sqrt(dx * dx + dz * dz)
	var pad_mask := 1.0 - smoothstep(0.8, 7.5, pad_dist)
	var pad_y := -1.34 + 0.04 * sin(x * 0.16) * cos(z * 0.20)
	h = lerpf(h, minf(h, pad_y), pad_mask)

	# Hard safety clamp inside cabin clearance footprint + 1.5m margin so triangle interpolation
	# can NEVER push any terrain point above Y = -1.15m inside CLEARANCE_BOX.
	if dx <= 1.5 and dz <= 1.5:
		h = minf(h, -1.24)
	return h


func _build_valley_terrain() -> void:
	var grid := 176
	var span := 460.0
	var half := span * 0.5
	var center_z := -42.0
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	for iz: int in grid + 1:
		var vz := float(iz) / float(grid)
		var z := center_z - half + vz * span
		for ix: int in grid + 1:
			var vx := float(ix) / float(grid)
			var x := -half + vx * span
			var y := terrain_height(x, z)
			st.set_uv(Vector2(x * 0.1, z * 0.1))
			st.add_vertex(Vector3(x, y, z))

	var stride := grid + 1
	for iz: int in grid:
		for ix: int in grid:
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
	st.generate_tangents()
	var mesh := st.commit()
	mesh.surface_set_material(0, _terrain_mat)

	var mi := MeshInstance3D.new()
	mi.name = "ValleyTerrain"
	mi.mesh = mesh
	mi.layers = ALPINE_LAYER
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	mi.gi_mode = GeometryInstance3D.GI_MODE_STATIC
	add_child(mi)


func _build_frozen_lake() -> void:
	# Expansive frozen glacial lake sheet sitting at LAKE_LEVEL (-2.2m) across Z = -9..-188.
	# Vertex color red encodes local water column depth below LAKE_LEVEL for shore-ice shelf blending.
	var grid_x := 124
	var grid_z := 136
	var min_x := -86.0
	var max_x := 82.0
	var min_z := -188.0
	var max_z := -9.5

	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	var keep := PackedByteArray()
	keep.resize((grid_x + 1) * (grid_z + 1))

	for iz: int in grid_z + 1:
		var tz := float(iz) / float(grid_z)
		var z := lerpf(min_z, max_z, tz)
		for ix: int in grid_x + 1:
			var tx := float(ix) / float(grid_x)
			var x := lerpf(min_x, max_x, tx)
			var bed_y := terrain_height(x, z)
			var depth := clampf((LAKE_LEVEL - bed_y) / 3.8, 0.0, 1.0)
			var in_basin := bed_y < LAKE_LEVEL + 0.55 or _lake_basin_factor(x, z) > 0.04
			keep[iz * (grid_x + 1) + ix] = 1 if in_basin else 0
			st.set_normal(Vector3.UP)
			st.set_uv(Vector2(x * 0.04, z * 0.04))
			st.set_color(Color(depth, 0.0, 0.0, 1.0))
			st.add_vertex(Vector3(x, LAKE_LEVEL, z))

	var stride := grid_x + 1
	for iz: int in grid_z:
		for ix: int in grid_x:
			var a := iz * stride + ix
			var b := a + 1
			var c := a + stride
			var d := c + 1
			if keep[a] == 0 and keep[b] == 0 and keep[c] == 0 and keep[d] == 0:
				continue
			st.add_index(a)
			st.add_index(b)
			st.add_index(d)
			st.add_index(a)
			st.add_index(d)
			st.add_index(c)

	var mesh := st.commit()
	mesh.surface_set_material(0, _lake_mat)

	var mi := MeshInstance3D.new()
	mi.name = "FrozenLake"
	mi.mesh = mesh
	mi.layers = ALPINE_LAYER
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	add_child(mi)


# ---------------------------------------------------------------------------
# True 3D Sculpted Soaring Snow-Capped Alpine Mountain Massif Ring
# ---------------------------------------------------------------------------

func _ridge_noise(u: float, v: float) -> float:
	# Multi-octave deterministic ridged multifractal producing crisp rocky alpine pyramidal arêtes!
	var total := 0.0
	var amp := 0.52
	var freq := 1.0
	var x := u
	var y := v
	for _i: int in 4:
		var s := sin(x * freq * 1.7 + cos(y * freq * 1.3)) * cos(y * freq * 1.5 - sin(x * freq * 1.1))
		var r := 1.0 - absf(s)
		total += amp * (r * r)
		var nx := x * 0.80 - y * 0.60 + 2.31
		var ny := x * 0.60 + y * 0.80 + 4.17
		x = nx
		y = ny
		freq *= 2.05
		amp *= 0.48
	return total


func _mountain_elevation(ang: float, t_rad: float) -> float:
	# Dramatic U-shaped glacial alpine valley straight north (-PI/2) flanked by rugged pyramidal
	# Dolomite/Nordic peaks on left and right, leaving 45-55% open sky in the cabin's north window
	# for bright winter sky, stars, and the sweeping Aurora Borealis ribbon!
	var ridge_env := sin(PI * pow(clampf(t_rad, 0.0, 1.0), 0.78))
	ridge_env = maxf(ridge_env, 0.0)

	var ux := cos(ang) * (3.2 + t_rad * 2.8)
	var uz := sin(ang) * (3.2 + t_rad * 2.8)
	var multifractal := _ridge_noise(ux, uz)

	# Crisp jagged pyramidal crestline harmonics.
	var r1 := 1.0 - absf(sin(ang * 5.0 + 0.55))
	var r2 := 1.0 - absf(sin(ang * 11.0 - 0.80 + t_rad * 2.1))
	var r3 := 1.0 - absf(sin(ang * 21.0 + 1.45 - t_rad * 3.2))
	var r4 := 1.0 - absf(cos(ang * 37.0 - 0.40 + t_rad * 4.8))
	var jagged := 0.32 * (r1 * r1) + 0.30 * (r2 * r2) + 0.24 * (r3 * r3) + 0.14 * r4

	# U-shaped glacial valley saddle carved cleanly straight north (ang = -PI/2) so 45-55% of
	# the panoramic north window stays open sky!
	var d_north := wrapf(ang - (-PI * 0.5), -PI, PI)
	var saddle_u := exp(-pow(d_north / 0.25, 2.0))
	var base_range := (24.0 + 16.0 * jagged + 14.0 * multifractal) * (1.0 - 0.56 * saddle_u)

	# Rugged flanking pyramidal Dolomite/Nordic peaks framing left and right of the U-shaped north valley!
	var d_hero_l := wrapf(ang - (-PI * 0.5 - 0.34), -PI, PI)   # Left hero Dolomite pyramidal peak
	var d_hero_r := wrapf(ang - (-PI * 0.5 + 0.31), -PI, PI)   # Right hero pyramidal alpine peak
	var d_sub_r := wrapf(ang - (-PI * 0.5 + 0.09), -PI, PI)    # Distant lower crisp snow peak inside saddle
	var d_sub_l := wrapf(ang - (-PI * 0.5 - 0.14), -PI, PI)    # Secondary left glacial ridge spur
	var d_west := wrapf(ang - (-PI * 0.5 - 0.66), -PI, PI)     # Outer west alpine shoulder massif
	var d_east := wrapf(ang - (-PI * 0.5 + 0.62), -PI, PI)     # Outer east alpine shoulder massif

	# Sharp pyramidal ridge falloff with faceted arête ribs!
	var peak_l := exp(-absf(d_hero_l) / 0.17) * (32.0 + 12.0 * r3)
	var peak_r := exp(-absf(d_hero_r) / 0.18) * (35.0 + 13.0 * r3)
	var peak_sub := exp(-absf(d_sub_r) / 0.095) * (13.0 + 6.0 * r2) * smoothstep(0.32, 0.72, t_rad)
	var peak_sub_l := exp(-absf(d_sub_l) / 0.09) * (10.0 + 5.0 * r3) * smoothstep(0.28, 0.70, t_rad)
	var peak_w := exp(-absf(d_west) / 0.25) * (22.0 + 8.0 * r2)
	var peak_e := exp(-absf(d_east) / 0.25) * (24.0 + 8.0 * r2)

	# Diagonal couloir & arête ridges sculpting steep rocky facets down the mountain faces.
	var arete := (1.0 - absf(sin(ang * 31.0 + t_rad * 10.5))) * 8.0 * smoothstep(0.08, 0.75, t_rad) * (1.0 - 0.45 * saddle_u)
	var secondary_arete := (1.0 - absf(cos(ang * 55.0 - t_rad * 13.5))) * 4.5 * smoothstep(0.14, 0.80, t_rad)

	var total_h := (base_range + peak_l + peak_r + peak_sub + peak_sub_l + peak_w + peak_e + arete + secondary_arete) * ridge_env
	var base_y := lerpf(-2.0, -14.0, t_rad)
	return base_y + total_h


func _build_mountain_massif() -> void:
	# Pushed cleanly back (north face spanning Z = -195..-395) behind the expanded frozen lake!
	var seg_a := 360
	var seg_r := 44
	var inner_r := 162.0
	var outer_r := 368.0
	var center := Vector2(-2.0, -34.0)

	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	for ir: int in seg_r + 1:
		var tr := float(ir) / float(seg_r)
		var rad := lerpf(inner_r, outer_r, tr)
		for ia: int in seg_a + 1:
			var ta := float(ia) / float(seg_a)
			var ang := ta * TAU - PI
			var px := center.x + cos(ang) * rad
			var pz := center.y + sin(ang) * rad
			var py := _mountain_elevation(ang, tr)
			st.set_uv(Vector2(ta * 24.0, tr * 8.0))
			st.add_vertex(Vector3(px, py, pz))

	var stride := seg_a + 1
	for ir: int in seg_r:
		for ia: int in seg_a:
			var a := ir * stride + ia
			var b := a + 1
			var c := a + stride
			var d := c + 1
			# Upward/inward-facing winding toward the central alpine valley.
			st.add_index(a)
			st.add_index(c)
			st.add_index(d)
			st.add_index(a)
			st.add_index(d)
			st.add_index(b)

	st.generate_normals()
	st.generate_tangents()
	var mesh := st.commit()
	mesh.surface_set_material(0, _mountain_mat)

	var mi := MeshInstance3D.new()
	mi.name = "MountainMassif"
	mi.mesh = mesh
	mi.layers = ALPINE_LAYER
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	add_child(mi)


# ---------------------------------------------------------------------------
# Graceful Undulating Aurora Borealis Curtains (Seated in U-Shaped Valley Saddle)
# ---------------------------------------------------------------------------

func _build_aurora_curtains() -> void:
	_aurora_mats.clear()
	var specs := [
		# [name, center_z, base_y, height, span_x, arc_depth, x_bias, y_tilt, seed, intensity, low_detail_hide]
		["AuroraPrimary", -268.0, 32.0, 74.0, 155.0, 40.0, -4.0, 16.0, 0.4, 0.78, false],
		["AuroraSecondary", -306.0, 44.0, 82.0, 185.0, 52.0, -18.0, -12.0, 2.7, 0.52, true],
		["AuroraHighArc", -342.0, 62.0, 84.0, 210.0, 64.0, 10.0, 10.0, 5.1, 0.24, true],
	]

	for spec: Array in specs:
		var label: String = spec[0]
		var cz: float = spec[1]
		var by: float = spec[2]
		var h: float = spec[3]
		var span_x: float = spec[4]
		var arc_z: float = spec[5]
		var x_bias: float = spec[6]
		var y_tilt: float = spec[7]
		var seed_v: float = spec[8]
		var inten: float = spec[9]
		var hide_low: bool = spec[10]

		var seg_u := 72
		var seg_v := 12
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)

		for iv: int in seg_v + 1:
			var vv := float(iv) / float(seg_v)
			for iu: int in seg_u + 1:
				var uu := float(iu) / float(seg_u)
				var s := uu * 2.0 - 1.0
				# Sweeping organic S-curved ribbon arching gracefully through the U-shaped valley sky saddle!
				var x := x_bias + s * (span_x * 0.5) + 16.0 * sin(uu * PI * 1.5)
				var z := cz + (s * s) * arc_z + sin(uu * PI * 2.5 + seed_v) * 16.0
				var y := by + vv * h + s * y_tilt + sin(uu * PI * 2.0 + seed_v) * 6.5 * (1.0 - vv * 0.35)
				st.set_uv(Vector2(uu, vv))
				st.add_vertex(Vector3(x, y, z))

		var stride := seg_u + 1
		for iv: int in seg_v:
			for iu: int in seg_u:
				var a := iv * stride + iu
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
		var mat := ShaderMaterial.new()
		mat.shader = AURORA_SHADER
		mat.set_shader_parameter(&"curtain_seed", seed_v)
		mat.set_shader_parameter(&"intensity", inten)
		_aurora_mats.append(mat)
		mesh.surface_set_material(0, mat)

		var mi := MeshInstance3D.new()
		mi.name = label
		mi.mesh = mesh
		mi.layers = ALPINE_LAYER
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		add_child(mi)
		if hide_low:
			_low_detail_nodes.append(mi)


# ---------------------------------------------------------------------------
# Transform AABB helper, clearance & vista corridor guards, octant batching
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
	var gi := GeometryInstance3D.GI_MODE_STATIC if kind in ["GraniteBoulderA", "GraniteBoulderB", "AlpineCliffOutcrop"] else GeometryInstance3D.GI_MODE_DISABLED

	if frames.size() < 8:
		_add_multimesh(label, _kit_meshes[kind], frames, traits, shadow_mode, gi, low_detail_hide)
		return

	# Split wide 360-degree exterior batches into angular octants around the cabin
	# (and inner/outer distance rings for dense spruce batches) so frustum culling
	# skips off-screen sectors in both main pass and directional shadow cascades!
	var split_rings := kind in ["SnowSpruceTall", "SnowSpruceMid"]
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
		if split_rings and dx * dx + dz * dz >= 68.0 * 68.0:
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
	mmi.layers = ALPINE_LAYER
	mmi.cast_shadow = shadow_mode
	mmi.gi_mode = gi
	add_child(mmi)
	if low_detail_hide:
		_low_detail_nodes.append(mmi)


# ---------------------------------------------------------------------------
# Craggy Alpine Granite Cliffs & Snow-Capped Shoreline Boulders
# ---------------------------------------------------------------------------

func _build_cliffs_and_boulders() -> void:
	var cliff_f: Array[Transform3D] = []
	var cliff_t := PackedColorArray()
	var ba_f: Array[Transform3D] = []
	var ba_t := PackedColorArray()
	var bb_f: Array[Transform3D] = []
	var bb_t := PackedColorArray()

	# Dramatic granite cliff outcrops anchoring the west/east glacial lake headlands & far foothills!
	var cliff_specs := [
		[Vector3(-56.0, 0.0, -56.0), 0.55, Vector3(1.45, 1.35, 1.25)],
		[Vector3(-64.0, 0.0, -104.0), 0.92, Vector3(1.65, 1.55, 1.40)],
		[Vector3(-60.0, 0.0, -156.0), 0.42, Vector3(1.80, 1.65, 1.50)],
		[Vector3(52.0, 0.0, -54.0), -0.62, Vector3(1.40, 1.32, 1.22)],
		[Vector3(60.0, 0.0, -102.0), -0.88, Vector3(1.60, 1.50, 1.38)],
		[Vector3(56.0, 0.0, -154.0), -0.35, Vector3(1.78, 1.62, 1.45)],
		[Vector3(-42.0, 0.0, -196.0), 0.18, Vector3(1.95, 1.75, 1.55)],
		[Vector3(38.0, 0.0, -198.0), -0.22, Vector3(1.95, 1.80, 1.60)],
		[Vector3(-68.0, 0.0, 26.0), 2.15, Vector3(1.55, 1.45, 1.35)],
		[Vector3(58.0, 0.0, 24.0), -2.25, Vector3(1.50, 1.40, 1.32)],
	]
	for spec: Array in cliff_specs:
		var pos: Vector3 = spec[0]
		var yaw: float = spec[1]
		var sc: Vector3 = spec[2]
		pos.y = terrain_height(pos.x, pos.z) - 1.2
		_try_add("AlpineCliffOutcrop", _make_xform(pos, yaw, sc), cliff_f, cliff_t, Color(0.5, 0.5, 0.0, 1.0), 0.15)

	# Hero snow-capped granite boulders firmly embedded along the gentle foreground lake shores (outside X in [-13..13])!
	var hero_boulders := [
		["GraniteBoulderA", Vector3(-16.8, 0.0, -16.8), 0.45, Vector3(1.32, 1.12, 1.24)],
		["GraniteBoulderB", Vector3(-19.5, 0.0, -19.2), 1.75, Vector3(1.18, 1.05, 1.15)],
		["GraniteBoulderA", Vector3(-25.5, 0.0, -22.5), -0.62, Vector3(1.55, 1.28, 1.42)],
		["GraniteBoulderA", Vector3(16.6, 0.0, -16.8), -0.52, Vector3(1.28, 1.10, 1.22)],
		["GraniteBoulderB", Vector3(19.2, 0.0, -19.0), 2.10, Vector3(1.15, 1.02, 1.10)],
		["GraniteBoulderA", Vector3(24.8, 0.0, -22.2), 0.88, Vector3(1.48, 1.24, 1.36)],
		["GraniteBoulderA", Vector3(-37.5, 0.0, -32.0), 0.30, Vector3(1.70, 1.45, 1.55)],
		["GraniteBoulderA", Vector3(34.5, 0.0, -31.5), -1.10, Vector3(1.65, 1.38, 1.48)],
	]
	for spec: Array in hero_boulders:
		var kind: String = spec[0]
		var pos: Vector3 = spec[1]
		var yaw: float = spec[2]
		var sc: Vector3 = spec[3]
		var ty := terrain_height(pos.x, pos.z)
		pos.y = maxf(ty, LAKE_LEVEL - 0.10) - 0.36 * sc.y
		var xf := _make_xform(pos, yaw, sc, _rng.randf_range(-0.06, 0.06), _rng.randf_range(-0.06, 0.06))
		var tr := Color(_rng.randf(), _rng.randf(), 0.0, 1.0)
		if kind == "GraniteBoulderA":
			_try_add(kind, xf, ba_f, ba_t, tr, 0.12)
		else:
			_try_add(kind, xf, bb_f, bb_t, tr, 0.12)

	# Scattered alpine shoreline & forest boulders around the full 360-degree valley (grounded firmly!).
	for _i: int in 96:
		var ang := _rng.randf_range(0.0, TAU)
		var rad := _rng.randf_range(16.0, 92.0)
		var x := -4.0 + cos(ang) * rad
		var z := -24.0 + sin(ang) * rad
		var y := terrain_height(x, z)
		if y < LAKE_LEVEL - 0.25:
			continue
		# Skip steep bank edges so no boulder ever cantilevers awkwardly over a slope.
		var slope_x := absf(terrain_height(x + 1.5, z) - terrain_height(x - 1.5, z)) / 3.0
		var slope_z := absf(terrain_height(x, z + 1.5) - terrain_height(x, z - 1.5)) / 3.0
		if slope_x > 0.38 or slope_z > 0.38:
			continue
		var is_a := _rng.randf() < 0.48
		var s := _rng.randf_range(0.75, 1.65)
		var pos := Vector3(x, y - 0.38 * s, z)
		var xf := _make_xform(
			pos,
			_rng.randf_range(0.0, TAU),
			Vector3(s * _rng.randf_range(0.88, 1.18), s * _rng.randf_range(0.78, 1.12), s * _rng.randf_range(0.88, 1.18)),
			_rng.randf_range(-0.12, 0.12),
			_rng.randf_range(-0.12, 0.12),
		)
		var tr := Color(_rng.randf(), _rng.randf(), 0.0, 1.0)
		if is_a:
			_try_add("GraniteBoulderA", xf, ba_f, ba_t, tr, 0.12)
		else:
			_try_add("GraniteBoulderB", xf, bb_f, bb_t, tr, 0.12)

	_commit_batch("AlpineCliffOutcrops", "AlpineCliffOutcrop", cliff_f, cliff_t, true, false)
	_commit_batch("GraniteBouldersA", "GraniteBoulderA", ba_f, ba_t, true, false)
	_commit_batch("GraniteBouldersB", "GraniteBoulderB", bb_f, bb_t, true, true)


# ---------------------------------------------------------------------------
# 360-Degree Snow-Laden Spruce/Pine Forest, Frost Birches & Winter Junipers
# ---------------------------------------------------------------------------

func _build_alpine_forest() -> void:
	var tall_f: Array[Transform3D] = []
	var tall_t := PackedColorArray()
	var mid_f: Array[Transform3D] = []
	var mid_t := PackedColorArray()
	var pine_f: Array[Transform3D] = []
	var pine_t := PackedColorArray()
	var juniper_f: Array[Transform3D] = []
	var juniper_t := PackedColorArray()
	var birch_f: Array[Transform3D] = []
	var birch_t := PackedColorArray()

	# 1. Hero framing dark-evergreen Nordic spruces set back cleanly on left & right lake flanks (Z <= -16..-28),
	# leaving the widened central north sightline corridor (X in [-13..+13]) panoramic and breathing!
	var hero_spruces := [
		# Left lake shore framing theater
		["SnowSpruceTall", Vector3(-17.8, 0.0, -19.5), 0.42, 1.02],
		["SnowSpruceMid", Vector3(-20.5, 0.0, -16.8), 1.85, 0.96],
		["SnowSpruceTall", Vector3(-23.5, 0.0, -24.5), 2.75, 1.15],
		["SnowSpruceMid", Vector3(-27.8, 0.0, -18.5), 0.95, 1.04],
		["SnowSpruceTall", Vector3(-32.5, 0.0, -26.5), 4.10, 1.20],
		["SnowSpruceMid", Vector3(-36.5, 0.0, -17.5), 5.20, 1.08],
		["SnowPineTwisted", Vector3(-29.0, 0.0, -23.0), 1.35, 1.02],
		# Right lake shore framing theater
		["SnowSpruceTall", Vector3(17.6, 0.0, -19.0), 2.15, 1.04],
		["SnowSpruceMid", Vector3(20.2, 0.0, -16.4), 4.45, 0.94],
		["SnowSpruceTall", Vector3(23.2, 0.0, -23.5), 0.72, 1.16],
		["SnowSpruceMid", Vector3(27.0, 0.0, -18.2), 3.30, 1.04],
		["SnowSpruceTall", Vector3(32.0, 0.0, -25.0), 5.55, 1.18],
		["SnowSpruceMid", Vector3(28.5, 0.0, -15.6), 1.15, 1.00],
		["SnowPineTwisted", Vector3(28.8, 0.0, -22.5), -0.85, 1.02],
	]
	for spec: Array in hero_spruces:
		var kind: String = spec[0]
		var pos: Vector3 = spec[1]
		var yaw: float = spec[2]
		var s: float = spec[3]
		var ty := terrain_height(pos.x, pos.z)
		if ty < LAKE_LEVEL + 0.12:
			continue
		pos.y = ty - 0.18
		var xf := _make_xform(pos, yaw, Vector3(s, s * _rng.randf_range(0.95, 1.08), s), _rng.randf_range(-0.025, 0.025), _rng.randf_range(-0.025, 0.025))
		var tr := Color(_rng.randf(), _rng.randf(), 0.0, 1.0)
		match kind:
			"SnowSpruceTall":
				_try_add(kind, xf, tall_f, tall_t, tr, 0.25)
			"SnowSpruceMid":
				_try_add(kind, xf, mid_f, mid_t, tr, 0.25)
			"SnowPineTwisted":
				_try_add(kind, xf, pine_f, pine_t, tr, 0.25)

	# 2. Continuous lush dark-evergreen treeline along the far northern shore (Z = -187..-210)
	# cleanly behind the expanded frozen lake, dipping gently across the central valley saddle!
	for i: int in 256:
		var x := lerpf(-164.0, 160.0, float(i) / 255.0) + _rng.randf_range(-1.8, 1.8)
		var z := _rng.randf_range(-210.0, -187.5)
		var y := terrain_height(x, z)
		if y < LAKE_LEVEL + 0.02:
			continue
		var center_t := exp(-pow(x / 46.0, 2.0))
		var s := _rng.randf_range(0.82, 1.22) * lerpf(1.16, 0.80, center_t)
		var xf := _make_xform(
			Vector3(x, y - 0.22, z),
			_rng.randf_range(0.0, TAU),
			Vector3(s, s * _rng.randf_range(0.88, 1.14), s),
			_rng.randf_range(-0.03, 0.03),
			_rng.randf_range(-0.03, 0.03),
		)
		var tr := Color(_rng.randf(), _rng.randf(), 0.0, 1.0)
		var roll := _rng.randf()
		if roll < 0.56:
			_try_add("SnowSpruceTall", xf, tall_f, tall_t, tr, 0.25)
		elif roll < 0.90:
			_try_add("SnowSpruceMid", xf, mid_f, mid_t, tr, 0.25)
		else:
			_try_add("SnowPineTwisted", xf, pine_f, pine_t, tr, 0.25)

	# 3. Full 360-degree Nordic spruce & pine valley forest wrapping east, west, south, and lake shores!
	for _i: int in 460:
		var ang := _rng.randf_range(0.0, TAU)
		var rad := sqrt(_rng.randf()) * 148.0 + 20.0
		var x := -4.0 + cos(ang) * rad
		var z := -40.0 + sin(ang) * rad
		var y := terrain_height(x, z)
		if y < LAKE_LEVEL + 0.15:
			continue
		# Keep widened north sightline corridor (X in [-13..13]) and near foreground flanks (Z > -15.5) breathing!
		if absf(x) < 16.5 and z < -8.0 and z > -188.0:
			continue
		if z < -8.0 and z > -15.5 and absf(x) < 32.0:
			continue
		var s := _rng.randf_range(0.84, 1.42)
		var xf := _make_xform(
			Vector3(x, y - 0.16, z),
			_rng.randf_range(0.0, TAU),
			Vector3(s, s * _rng.randf_range(0.88, 1.16), s),
			_rng.randf_range(-0.035, 0.035),
			_rng.randf_range(-0.035, 0.035),
		)
		var tr := Color(_rng.randf(), _rng.randf(), 0.0, 1.0)
		var pick := _rng.randf()
		if pick < 0.46:
			_try_add("SnowSpruceTall", xf, tall_f, tall_t, tr, 0.25)
		elif pick < 0.84:
			_try_add("SnowSpruceMid", xf, mid_f, mid_t, tr, 0.25)
		else:
			_try_add("SnowPineTwisted", xf, pine_f, pine_t, tr, 0.25)

	# 4. Slender white-barked Frost Birch clusters along the sunlit lake coves & forest clearings!
	var birch_groves := [
		Vector3(-21.5, 0.0, -21.5),
		Vector3(-32.5, 0.0, -40.0),
		Vector3(-48.0, 0.0, -78.0),
		Vector3(21.2, 0.0, -21.0),
		Vector3(31.8, 0.0, -38.0),
		Vector3(46.0, 0.0, -76.0),
		Vector3(-38.0, 0.0, 14.0),
		Vector3(28.0, 0.0, 16.0),
		Vector3(-8.0, 0.0, 22.0),
	]
	for center_p: Vector3 in birch_groves:
		for _j: int in 4:
			var bx := center_p.x + _rng.randf_range(-4.5, 4.5)
			var bz := center_p.z + _rng.randf_range(-4.5, 4.5)
			var by := terrain_height(bx, bz)
			if by < LAKE_LEVEL + 0.15:
				continue
			var s := _rng.randf_range(0.82, 1.24)
			var xf := _make_xform(
				Vector3(bx, by - 0.10, bz),
				_rng.randf_range(0.0, TAU),
				Vector3(s, s * _rng.randf_range(0.90, 1.15), s),
				_rng.randf_range(-0.04, 0.04),
				_rng.randf_range(-0.04, 0.04),
			)
			_try_add("FrostBirch", xf, birch_f, birch_t, Color(_rng.randf(), _rng.randf(), 0.0, 1.0), 0.18)

	# 5. Low snow-dusted Winter Junipers hugging shoreline boulders & forest edges!
	for _i: int in 110:
		var ang := _rng.randf_range(0.0, TAU)
		var rad := _rng.randf_range(13.0, 74.0)
		var x := -4.0 + cos(ang) * rad
		var z := -18.0 + sin(ang) * rad
		var y := terrain_height(x, z)
		if y < LAKE_LEVEL + 0.12:
			continue
		var s := _rng.randf_range(0.75, 1.38)
		var xf := _make_xform(
			Vector3(x, y - 0.06, z),
			_rng.randf_range(0.0, TAU),
			Vector3(s, s * _rng.randf_range(0.85, 1.15), s),
			_rng.randf_range(-0.06, 0.06),
			_rng.randf_range(-0.06, 0.06),
		)
		_try_add("WinterJuniper", xf, juniper_f, juniper_t, Color(_rng.randf(), _rng.randf(), 0.0, 1.0), 0.12)

	_commit_batch("SnowSpruceTallBatch", "SnowSpruceTall", tall_f, tall_t, true, false)
	_commit_batch("SnowSpruceMidBatch", "SnowSpruceMid", mid_f, mid_t, true, false)
	_commit_batch("SnowPineTwistedBatch", "SnowPineTwisted", pine_f, pine_t, true, false)
	_commit_batch("FrostBirchBatch", "FrostBirch", birch_f, birch_t, true, true)
	_commit_batch("WinterJuniperBatch", "WinterJuniper", juniper_f, juniper_t, false, true)


# ---------------------------------------------------------------------------
# Gentle Layered Falling Snowflakes (strictly outside cabin CLEARANCE_BOX)
# ---------------------------------------------------------------------------

func _build_snowfall() -> void:
	var quad := QuadMesh.new()
	quad.size = Vector2(1.0, 1.0)

	# Near atmospheric snowfall layer wrapping the cabin + rich foreground lake-vista veil
	# (strictly outside CLEARANCE_BOX + drift margin!).
	_build_snow_layer("SnowfallNear", quad, _snowfall_near_mat, 920, 6.0, 38.0, 0.065, 0.135, false, true)
	# Far atmospheric snow curtain drifting softly across the frozen lake & pines (hidden in low_detail).
	_build_snow_layer("SnowfallFar", quad, _snowfall_far_mat, 640, 22.0, 66.0, 0.12, 0.21, true, false)


func _build_snow_layer(
	label: String,
	quad: QuadMesh,
	mat: ShaderMaterial,
	count: int,
	r_min: float,
	r_max: float,
	size_min: float,
	size_max: float,
	low_detail_hide: bool,
	include_north_veil: bool,
) -> void:
	var frames: Array[Transform3D] = []
	var traits := PackedColorArray()
	var safe_clearance := CLEARANCE_BOX.grow(1.8)

	# Foreground north-vista snow veil (X in [-22..22], Z in [-36..-11.0]) so snowfall reads clearly through panoramic glass!
	if include_north_veil:
		var veil_count := mini(360, count / 2)
		for i: int in veil_count:
			var x := _rng.randf_range(-22.0, 22.0)
			var z := _rng.randf_range(-36.0, -11.2)
			var y := _rng.randf_range(2.5, 15.5)
			var s := _rng.randf_range(size_min, size_max)
			frames.append(Transform3D(Basis.IDENTITY.scaled(Vector3.ONE * s), Vector3(x, y, z)))
			traits.append(Color(
				_rng.randf(),
				_rng.randf_range(0.68, 1.32),
				_rng.randf_range(0.35, 1.05),
				float(i) / float(maxi(1, veil_count)),
			))

	var attempts := 0
	while frames.size() < count and attempts < count * 4:
		attempts += 1
		var ang := _rng.randf_range(0.0, TAU)
		var rad := _rng.randf_range(r_min, r_max)
		var x := -6.0 + cos(ang) * rad
		var z := -12.0 + sin(ang) * rad
		var y := _rng.randf_range(3.5, 16.5)
		var pos := Vector3(x, y, z)
		if safe_clearance.has_point(Vector3(x, 2.0, z)):
			continue
		var s := _rng.randf_range(size_min, size_max)
		frames.append(Transform3D(Basis.IDENTITY.scaled(Vector3.ONE * s), pos))
		traits.append(Color(
			_rng.randf(),
			_rng.randf_range(0.68, 1.32),
			_rng.randf_range(0.35, 1.05),
			float(frames.size() - 1) / float(maxi(1, count)),
		))

	if frames.is_empty():
		return
	var mesh := quad.duplicate() as QuadMesh
	mesh.material = mat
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
	mmi.layers = ALPINE_LAYER
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mmi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	add_child(mmi)
	if low_detail_hide:
		_low_detail_nodes.append(mmi)
