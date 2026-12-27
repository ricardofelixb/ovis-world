extends Node3D

# Mirrors District's visibility layer so the main camera and sky probes see the
# rainforest canyon while interior-only mirrors skip exterior geometry.
const JUNGLE_LAYER := 1 << 5
const RIVER_LEVEL := -2.2
const PLUNGE_POS := Vector2(0.4, -26.4)
const SIDE_PLUNGE_POS := Vector2(-4.7, -27.2)

# Pavilion clearance box: X in [-30.0, 18.0], Z in [-8.5, 8.5], Y in [-1.0, 12.0].
# Kept 100% free of terrain, cliffs, rocks, trunks, crowns, fronds, ferns, vines, mist, and fireflies.
const CLEARANCE_BOX := AABB(Vector3(-30.0, -1.0, -8.5), Vector3(48.0, 13.0, 17.0))
# Keep the river spur separate so both banks can still grow right up to the nave.
const RIVER_DECK := AABB(Vector3(-3.1, -1, -13), Vector3(6.2, 6.5, 5.5))
const CLEARANCE_MARGIN := 0.35
const FIREFLY_MAX_DRIFT := 0.42

const KIT_SCENE := preload("res://decor/jungle/jungle_kit.scn")
const WATER_SHADER := preload("res://decor/jungle/water.gdshader")
const WATERFALL_SHADER := preload("res://decor/jungle/waterfall.gdshader")
const MIST_SHADER := preload("res://decor/jungle/mist.gdshader")
const FOLIAGE_SHADER := preload("res://decor/jungle/foliage.gdshader")
const FOLIAGE_STATIC_SHADER := preload("res://decor/jungle/foliage_static.gdshader")
const ROCK_MOSS_SHADER := preload("res://decor/jungle/rock_moss.gdshader")
const TERRAIN_SHADER := preload("res://decor/jungle/terrain.gdshader")
const FIREFLIES_SHADER := preload("res://decor/jungle/fireflies.gdshader")

var _cliff_transform := _make_xform(Vector3(-1.0, -3.2, -33.6), 0.03, Vector3(1.14, 1.06, 1.06))
var _rng := RandomNumberGenerator.new()
var _kit_meshes: Dictionary[String, ArrayMesh] = {}
var _kit_aabbs: Dictionary[String, AABB] = {}

var _water_mat := ShaderMaterial.new()
var _waterfall_main_mat := ShaderMaterial.new()
var _waterfall_side_mat := ShaderMaterial.new()
var _mist_mat := ShaderMaterial.new()
var _rock_mat := ShaderMaterial.new()
var _terrain_mat := ShaderMaterial.new()
var _ridge_mat := ShaderMaterial.new()
var _fireflies_mat := ShaderMaterial.new()
var _bark_mat := StandardMaterial3D.new()
var _bamboo_mat := StandardMaterial3D.new()
var _bark_textured := false
var _bamboo_textured := false
var _foliage_mats: Dictionary[String, ShaderMaterial] = {}
var _static_foliage_mats: Dictionary[String, ShaderMaterial] = {}

var _low_detail_nodes: Array[Node3D] = []
var _placed_bounds: Array[Dictionary] = []

var _hour := 11.0
var _rain := 0.0
var _cloud := 0.0
var _sun_direction := Vector3(0.32, 0.78, -0.54).normalized()
var _reduce_flashes := false
var _reduced_motion := false
var _low_detail := false
var _last_bark_rain := -1.0
var _last_bark_tex := false
var _last_bamboo_tex := false


func _init() -> void:
	_setup_materials()
	_sync_atmosphere()


func _ready() -> void:
	_rng.seed = 907311
	_placed_bounds.clear()
	_low_detail_nodes.clear()
	_load_kit_meshes()
	_build_terrain()
	_build_river_water()
	_build_mountain_ridges()
	_build_cliffs_and_rocks()
	_build_waterfall()
	_build_flora()
	_build_mist()
	_build_fireflies()
	_apply_detail_visibility()
	_sync_atmosphere()


# ---------------------------------------------------------------------------
# Public District-parity API + inspection helpers
# ---------------------------------------------------------------------------

func set_hour(hour: float) -> void:
	_hour = fposmod(hour, 24.0)
	_sync_atmosphere()


func set_rain(amount: float) -> void:
	_rain = clampf(amount, 0.0, 1.0)
	_sync_atmosphere()


func set_sky(sun: Vector3, cloud: float, reduce_flashes: bool) -> void:
	_sun_direction = sun.normalized() if sun.length_squared() > 0.001 else Vector3(0.32, 0.78, -0.54).normalized()
	_cloud = clampf(cloud, 0.0, 1.0)
	_reduce_flashes = reduce_flashes
	_sync_atmosphere()


func set_reduced_motion(enabled: bool) -> void:
	_reduced_motion = enabled
	_sync_atmosphere()


func set_atmosphere(hour: float, rain: float, sun: Vector3, cloud: float, reduce_flashes: bool, still: bool) -> void:
	_hour = fposmod(hour, 24.0)
	_rain = clampf(rain, 0.0, 1.0)
	_sun_direction = sun.normalized() if sun.length_squared() > 0.001 else Vector3(0.32, 0.78, -0.54).normalized()
	_cloud = clampf(cloud, 0.0, 1.0)
	_reduce_flashes = reduce_flashes
	_reduced_motion = still
	_sync_atmosphere()


func set_reflections(enabled: bool) -> void:
	_water_mat.set_shader_parameter(&"reflections", enabled)


func set_low_detail(enabled: bool) -> void:
	_low_detail = enabled
	_apply_detail_visibility()
	_sync_atmosphere()


func get_placed_aabbs() -> Array[Dictionary]:
	return _placed_bounds


func get_clearance_violations() -> Array[Dictionary]:
	var violations: Array[Dictionary] = []
	for entry: Dictionary in _placed_bounds:
		var box: AABB = entry["aabb"]
		if box.intersects(CLEARANCE_BOX) or box.intersects(RIVER_DECK):
			violations.append(entry)
	return violations


func get_kit_mesh_names() -> PackedStringArray:
	var names := PackedStringArray()
	for key: String in _kit_meshes.keys():
		names.append(key)
	names.sort()
	return names


func bind_pbr_textures(material_key: String, albedo: Texture2D, normal: Texture2D = null, ao: Texture2D = null, tile_metres: float = 0.0) -> void:
	if albedo == null:
		return
	match material_key:
		"mossy_rock":
			_rock_mat.set_shader_parameter(&"albedo_tex", albedo)
			if normal != null:
				_rock_mat.set_shader_parameter(&"normal_tex", normal)
			if ao != null:
				_rock_mat.set_shader_parameter(&"ao_tex", ao)
				_rock_mat.set_shader_parameter(&"use_ao", true)
			else:
				_rock_mat.set_shader_parameter(&"use_ao", false)
			if tile_metres > 0.01:
				_rock_mat.set_shader_parameter(&"uv_tiling", 1.0 / tile_metres)
			_rock_mat.set_shader_parameter(&"use_textures", true)
		"jungle_ground":
			_terrain_mat.set_shader_parameter(&"albedo_tex", albedo)
			if normal != null:
				_terrain_mat.set_shader_parameter(&"normal_tex", normal)
			if ao != null:
				_terrain_mat.set_shader_parameter(&"ao_tex", ao)
				_terrain_mat.set_shader_parameter(&"use_ao", true)
			else:
				_terrain_mat.set_shader_parameter(&"use_ao", false)
			if tile_metres > 0.01:
				_terrain_mat.set_shader_parameter(&"tex_scale", 1.0 / tile_metres)
			_terrain_mat.set_shader_parameter(&"use_textures", true)
		"bark":
			_bark_textured = true
			_apply_standard_pbr(_bark_mat, albedo, normal, ao)
			_sync_atmosphere()
		"bamboo":
			_bamboo_textured = true
			_apply_standard_pbr(_bamboo_mat, albedo, normal, ao)
			_sync_atmosphere()
		_:
			if _foliage_mats.has(material_key):
				var fmat: ShaderMaterial = _foliage_mats[material_key]
				fmat.set_shader_parameter(&"albedo_tex", albedo)
				if normal != null:
					fmat.set_shader_parameter(&"normal_tex", normal)
				fmat.set_shader_parameter(&"use_textures", true)
			if _static_foliage_mats.has(material_key):
				var smat: ShaderMaterial = _static_foliage_mats[material_key]
				smat.set_shader_parameter(&"albedo_tex", albedo)
				if normal != null:
					smat.set_shader_parameter(&"normal_tex", normal)
				smat.set_shader_parameter(&"use_textures", true)


func _apply_standard_pbr(mat: StandardMaterial3D, albedo: Texture2D, normal: Texture2D, ao: Texture2D) -> void:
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


# ---------------------------------------------------------------------------
# Atmosphere & material synchronization
# ---------------------------------------------------------------------------

func _setup_materials() -> void:
	_water_mat.shader = WATER_SHADER
	_water_mat.set_shader_parameter(&"river_level", RIVER_LEVEL)
	_water_mat.set_shader_parameter(&"plunge_pos", PLUNGE_POS)
	_water_mat.set_shader_parameter(&"plunge_radius", 6.4)

	_waterfall_main_mat.shader = WATERFALL_SHADER
	_waterfall_main_mat.set_shader_parameter(&"flow_speed", 1.55)
	_waterfall_main_mat.set_shader_parameter(&"stream_density", 1.0)

	_waterfall_side_mat.shader = WATERFALL_SHADER
	_waterfall_side_mat.set_shader_parameter(&"flow_speed", 1.32)
	_waterfall_side_mat.set_shader_parameter(&"stream_density", 0.88)

	_mist_mat.shader = MIST_SHADER

	_rock_mat.shader = ROCK_MOSS_SHADER
	_rock_mat.set_shader_parameter(&"river_level", RIVER_LEVEL)
	_rock_mat.set_shader_parameter(&"plunge_pos", PLUNGE_POS)
	_rock_mat.set_shader_parameter(&"splash_radius", 13.5)

	_terrain_mat.shader = TERRAIN_SHADER
	_terrain_mat.set_shader_parameter(&"river_level", RIVER_LEVEL)
	_terrain_mat.set_shader_parameter(&"is_ridge", false)

	_ridge_mat.shader = TERRAIN_SHADER
	_ridge_mat.set_shader_parameter(&"river_level", RIVER_LEVEL)
	_ridge_mat.set_shader_parameter(&"is_ridge", true)

	_fireflies_mat.shader = FIREFLIES_SHADER

	_bark_mat.albedo_color = Color("3a2f23")
	_bark_mat.roughness = 0.88
	_bark_mat.metallic_specular = 0.30

	_bamboo_mat.albedo_color = Color("587230")
	_bamboo_mat.roughness = 0.34
	_bamboo_mat.metallic_specular = 0.50

	var leaf_specs := {
		"leaf_broad": {
			"base": Color("1f4d18"),
			"tip": Color("477a22"),
			"sss": Color("5f8f1c"),
			"rough": 0.38,
			"sway": 0.14,
			"veins": 14.0,
		},
		"leaf_palm": {
			"base": Color("24571c"),
			"tip": Color("4f8426"),
			"sss": Color("699820"),
			"rough": 0.42,
			"sway": 0.20,
			"veins": 10.0,
		},
		"leaf_fern": {
			"base": Color("2c641f"),
			"tip": Color("61992c"),
			"sss": Color("7bb028"),
			"rough": 0.46,
			"sway": 0.17,
			"veins": 16.0,
		},
		"vine": {
			"base": Color("1d4716"),
			"tip": Color("3f701e"),
			"sss": Color("55851b"),
			"rough": 0.44,
			"sway": 0.22,
			"veins": 9.0,
		},
	}
	for key: String in leaf_specs.keys():
		var spec: Dictionary = leaf_specs[key]
		var mat := ShaderMaterial.new()
		mat.shader = FOLIAGE_SHADER
		var base_c: Color = spec["base"]
		var tip_c: Color = spec["tip"]
		var sss_c: Color = spec["sss"]
		var rough: float = spec["rough"]
		var sway: float = spec["sway"]
		var veins: float = spec["veins"]
		mat.set_shader_parameter(&"base_tint", Vector3(base_c.r, base_c.g, base_c.b))
		mat.set_shader_parameter(&"tip_tint", Vector3(tip_c.r, tip_c.g, tip_c.b))
		mat.set_shader_parameter(&"backlight_tint", Vector3(sss_c.r, sss_c.g, sss_c.b))
		mat.set_shader_parameter(&"base_roughness", rough)
		mat.set_shader_parameter(&"sway_strength", sway)
		mat.set_shader_parameter(&"vein_scale", veins)
		_foliage_mats[key] = mat

		var smat := ShaderMaterial.new()
		smat.shader = FOLIAGE_STATIC_SHADER
		smat.set_shader_parameter(&"base_tint", Vector3(base_c.r, base_c.g, base_c.b))
		smat.set_shader_parameter(&"tip_tint", Vector3(tip_c.r, tip_c.g, tip_c.b))
		smat.set_shader_parameter(&"backlight_tint", Vector3(sss_c.r, sss_c.g, sss_c.b))
		smat.set_shader_parameter(&"base_roughness", rough)
		smat.set_shader_parameter(&"vein_scale", veins)
		_static_foliage_mats[key] = smat


func _sync_atmosphere() -> void:
	var noon := 12.0 - absf(_hour - 12.0)
	var daylight := smoothstep(4.7, 7.8, noon)
	var dusk := 4.0 * daylight * (1.0 - daylight) * (1.0 - maxf(_cloud, _rain))

	_water_mat.set_shader_parameter(&"hour", _hour)
	_water_mat.set_shader_parameter(&"rain", _rain)
	_water_mat.set_shader_parameter(&"daylight", daylight)
	_water_mat.set_shader_parameter(&"dusk", dusk)
	_water_mat.set_shader_parameter(&"cloud", _cloud)
	_water_mat.set_shader_parameter(&"still", _reduced_motion)
	_water_mat.set_shader_parameter(&"low_detail", _low_detail)
	_water_mat.set_shader_parameter(&"sun_direction", _sun_direction)

	for wf_mat: ShaderMaterial in [_waterfall_main_mat, _waterfall_side_mat]:
		wf_mat.set_shader_parameter(&"rain", _rain)
		wf_mat.set_shader_parameter(&"daylight", daylight)
		wf_mat.set_shader_parameter(&"dusk", dusk)
		wf_mat.set_shader_parameter(&"cloud", _cloud)
		wf_mat.set_shader_parameter(&"still", _reduced_motion)
		wf_mat.set_shader_parameter(&"low_detail", _low_detail)

	_mist_mat.set_shader_parameter(&"rain", _rain)
	_mist_mat.set_shader_parameter(&"daylight", daylight)
	_mist_mat.set_shader_parameter(&"dusk", dusk)
	_mist_mat.set_shader_parameter(&"cloud", _cloud)
	_mist_mat.set_shader_parameter(&"still", _reduced_motion)
	_mist_mat.set_shader_parameter(&"low_detail", _low_detail)

	_rock_mat.set_shader_parameter(&"rain", _rain)
	_rock_mat.set_shader_parameter(&"daylight", daylight)
	_rock_mat.set_shader_parameter(&"cloud", _cloud)
	_rock_mat.set_shader_parameter(&"low_detail", _low_detail)

	for tmat: ShaderMaterial in [_terrain_mat, _ridge_mat]:
		tmat.set_shader_parameter(&"rain", _rain)
		tmat.set_shader_parameter(&"daylight", daylight)
		tmat.set_shader_parameter(&"dusk", dusk)
		tmat.set_shader_parameter(&"cloud", _cloud)
		tmat.set_shader_parameter(&"low_detail", _low_detail)

	_fireflies_mat.set_shader_parameter(&"daylight", daylight)
	_fireflies_mat.set_shader_parameter(&"dusk", dusk)
	_fireflies_mat.set_shader_parameter(&"rain", _rain)
	_fireflies_mat.set_shader_parameter(&"dim", _reduce_flashes)
	_fireflies_mat.set_shader_parameter(&"still", _reduced_motion)

	for key: String in _foliage_mats.keys():
		var fmat: ShaderMaterial = _foliage_mats[key]
		fmat.set_shader_parameter(&"rain", _rain)
		fmat.set_shader_parameter(&"daylight", daylight)
		fmat.set_shader_parameter(&"cloud", _cloud)
		fmat.set_shader_parameter(&"dusk", dusk)
		fmat.set_shader_parameter(&"still", _reduced_motion)
		fmat.set_shader_parameter(&"low_detail", _low_detail)
		var smat: ShaderMaterial = _static_foliage_mats[key]
		smat.set_shader_parameter(&"rain", _rain)
		smat.set_shader_parameter(&"daylight", daylight)
		smat.set_shader_parameter(&"dusk", dusk)
		smat.set_shader_parameter(&"low_detail", _low_detail)

	# Rain makes trunks and bamboo canes glossier & darker.
	# Modulate from Color.WHITE when Track F scanned PBR textures are bound so albedo is never double-darkened.
	if absf(_rain - _last_bark_rain) > 0.0005 or _bark_textured != _last_bark_tex or _bamboo_textured != _last_bamboo_tex:
		_last_bark_rain = _rain
		_last_bark_tex = _bark_textured
		_last_bamboo_tex = _bamboo_textured
		if _bark_textured:
			_bark_mat.albedo_color = Color.WHITE.lerp(Color(0.56, 0.54, 0.52), _rain * 0.72)
			_bark_mat.roughness = lerpf(1.0, 0.36, _rain)
		else:
			_bark_mat.albedo_color = Color("3a2f23").lerp(Color("1e1812"), _rain * 0.65)
			_bark_mat.roughness = lerpf(0.88, 0.28, _rain)
		if _bamboo_textured:
			_bamboo_mat.albedo_color = Color.WHITE.lerp(Color(0.66, 0.64, 0.60), _rain * 0.60)
			_bamboo_mat.roughness = lerpf(1.0, 0.34, _rain)
		else:
			_bamboo_mat.albedo_color = Color("587230").lerp(Color("34471a"), _rain * 0.5)
			_bamboo_mat.roughness = lerpf(0.34, 0.14, _rain)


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
			var mat_name := orig.resource_name if orig != null else "mossy_rock"
			copy.surface_set_material(s, _material_for_key(mat_name))
		_kit_meshes[label] = copy
		_kit_aabbs[label] = copy.get_aabb()
	kit_root.free()


func _material_for_key(key: String) -> Material:
	match key:
		"mossy_rock":
			return _rock_mat
		"jungle_ground":
			return _terrain_mat
		"bark":
			return _bark_mat
		"bamboo":
			return _bamboo_mat
		_:
			if _foliage_mats.has(key):
				return _foliage_mats[key]
			return _rock_mat


func static_material_for_key(key: String) -> Material:
	if _static_foliage_mats.has(key):
		return _static_foliage_mats[key]
	return _material_for_key(key)


# ---------------------------------------------------------------------------
# Analytic valley terrain & river canyon heightfield
# ---------------------------------------------------------------------------

func _river_info(x: float, z: float) -> Vector2:
	# Returns Vector2(distance_to_river_centerline, half_width_at_nearest_point).
	# River runs west-to-east north of pavilion (widening into the waterfall plunge pool),
	# then curves south-southeast around the pavilion's eastern flank.
	var pts: PackedVector2Array = PackedVector2Array([
		Vector2(-120.0, -32.0),
		Vector2(-68.0, -26.0),
		Vector2(-32.0, -21.5),
		Vector2(-10.0, -20.5),
		Vector2(0.0, -21.5),
		Vector2(14.0, -19.5),
		Vector2(25.5, -11.5),
		Vector2(30.5, 2.0),
		Vector2(35.0, 20.0),
		Vector2(48.0, 48.0),
		Vector2(76.0, 96.0),
	])
	var widths: PackedFloat32Array = PackedFloat32Array([
		7.0, 7.5, 8.2, 9.2, 10.6, 8.8, 7.2, 6.8, 7.4, 8.5, 10.5
	])
	var p := Vector2(x, z)
	var best_d := 1e9
	var best_w := 7.0
	for i: int in pts.size() - 1:
		var a := pts[i]
		var b := pts[i + 1]
		var ab := b - a
		var len_sq := ab.length_squared()
		var t := clampf((p - a).dot(ab) / maxf(len_sq, 1e-4), 0.0, 1.0)
		var proj := a + ab * t
		var d := p.distance_to(proj)
		if d < best_d:
			best_d = d
			best_w = lerpf(widths[i], widths[i + 1], t)
	return Vector2(best_d, best_w)


func terrain_height(x: float, z: float) -> float:
	# Natural organic undulating rainforest valley floor.
	var n1 := sin(x * 0.045 + 0.4) * cos(z * 0.052 - 0.3)
	var n2 := sin(x * 0.11 - z * 0.08 + 1.2) * 0.45
	var n3 := cos(x * 0.23 + z * 0.19 - 0.7) * 0.18
	var hills := 0.8 + 1.9 * n1 + 1.1 * n2 + 0.45 * n3

	# North cliff highland plateau behind the waterfall gorge (Z < -31).
	var north_gorge := smoothstep(-27.5, -40.0, z) * (13.8 + 3.2 * sin(x * 0.055 + 0.8) + 1.5 * cos(x * 0.14))
	# Gentle surrounding valley rim rising beyond radius 36m in all directions.
	var radial := Vector2(x + 6.0, z).length()
	var bowl := smoothstep(34.0, 125.0, radial) * (12.0 + 4.5 * sin(atan2(z, x) * 3.0 + 0.6))
	var h := hills + north_gorge + bowl

	# Carve the river canyon & emerald plunge pool cleanly below RIVER_LEVEL (-2.2m).
	var rv := _river_info(x, z)
	var r_dist := rv.x
	var r_half := rv.y
	var river_t := 1.0 - smoothstep(r_half * 0.55, r_half * 1.48, r_dist)
	var channel_depth := -4.75 + 2.15 * smoothstep(0.0, r_half * 0.95, r_dist)
	h = lerpf(h, channel_depth, river_t)

	# Extra deep sculpted emerald basin directly beneath the waterfall plunge!
	var plunge_d := Vector2(x - PLUNGE_POS.x, z - (PLUNGE_POS.y + 4.2)).length()
	var pool_t := 1.0 - smoothstep(3.5, 11.5, plunge_d)
	h = lerpf(h, minf(h, -5.2), pool_t * 0.85)

	# Natural mossy riverbank promontories framing the left and right edges of the plunge pool view
	# (keeping the central sightline open to clear water while giving dry grounded soil for hero
	# tree ferns and banana palms safely outside CLEARANCE_BOX!).
	var left_bank := exp(-pow((x + 15.8) / 5.2, 2.0) - pow((z + 13.6) / 3.2, 2.0))
	var right_bank := exp(-pow((x - 15.6) / 5.2, 2.0) - pow((z + 13.8) / 3.2, 2.0))
	h = maxf(h, lerpf(h, -0.85, clampf(left_bank + right_bank, 0.0, 1.0)))

	# Strictly flatten the pavilion terrace pad below CLEARANCE_BOX bottom (Y = -1.0m).
	# Compute signed exterior distance from the clearance box XZ rectangle [-30..18] x [-8.5..8.5].
	var dx := maxf(maxf(-30.0 - x, x - 18.0), 0.0)
	var dz := maxf(maxf(-8.5 - z, z - 8.5), 0.0)
	var pad_dist := sqrt(dx * dx + dz * dz)
	var pad_mask := 1.0 - smoothstep(0.8, 5.8, pad_dist)
	var pad_y := -1.36 + 0.06 * sin(x * 0.18) * cos(z * 0.22)
	h = lerpf(h, minf(h, pad_y), pad_mask)

	# Hard safety clamp inside the clearance footprint + 1.0m buffer so triangle interpolation
	# can NEVER push any terrain point above Y = -1.15m inside CLEARANCE_BOX.
	# Include a full terrain cell around the spur so every supporting triangle stays below it.
	if (dx <= 1.2 and dz <= 1.2) or RIVER_DECK.grow(280.0 / 128.0).has_point(Vector3(x, 0, z)):
		h = minf(h, -1.22)
	return h


func _build_terrain() -> void:
	# Smooth 128x128 indexed valley terrain spanning [-140, 140] x [-140, 140].
	var grid := 128
	var span := 280.0
	var half := span * 0.5
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	for iz: int in grid + 1:
		var vz := float(iz) / float(grid)
		var z := -half + vz * span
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
	mi.layers = JUNGLE_LAYER
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	mi.gi_mode = GeometryInstance3D.GI_MODE_STATIC
	add_child(mi)


func _build_river_water() -> void:
	# Smooth water sheet sitting at RIVER_LEVEL (-2.2m), covering the entire curving river & plunge pool.
	# Vertex color red encodes local water column depth as a clean fallback when depth texture is absent.
	var grid_x := 96
	var grid_z := 84
	var min_x := -115.0
	var max_x := 85.0
	var min_z := -36.0
	var max_z := 98.0

	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	var keep: PackedByteArray = PackedByteArray()
	keep.resize((grid_x + 1) * (grid_z + 1))

	for iz: int in grid_z + 1:
		var tz := float(iz) / float(grid_z)
		var z := lerpf(min_z, max_z, tz)
		for ix: int in grid_x + 1:
			var tx := float(ix) / float(grid_x)
			var x := lerpf(min_x, max_x, tx)
			var bed_y := terrain_height(x, z)
			var depth := clampf((RIVER_LEVEL - bed_y) / 5.0, 0.0, 1.0)
			var rv := _river_info(x, z)
			var near_river := rv.x <= rv.y * 1.45 or bed_y < RIVER_LEVEL + 0.35
			keep[iz * (grid_x + 1) + ix] = 1 if near_river else 0
			st.set_normal(Vector3.UP)
			st.set_uv(Vector2(x * 0.05, z * 0.05))
			st.set_color(Color(depth, 0.0, 0.0, 1.0))
			st.add_vertex(Vector3(x, RIVER_LEVEL, z))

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
	mesh.surface_set_material(0, _water_mat)

	var mi := MeshInstance3D.new()
	mi.name = "RiverWater"
	mi.mesh = mesh
	mi.layers = JUNGLE_LAYER
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	add_child(mi)


func _build_mountain_ridges() -> void:
	# Two full 360-degree layered atmospheric rainforest mountain ridge rings in the distance.
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	var segs := 144
	var rings := [
		{"radius": 165.0, "base_y": -18.0, "peak": 46.0, "phase": 0.4},
		{"radius": 285.0, "base_y": -22.0, "peak": 88.0, "phase": 2.1},
	]
	var vert_offset := 0
	for ring_spec: Dictionary in rings:
		var rad: float = ring_spec["radius"]
		var base_y: float = ring_spec["base_y"]
		var peak: float = ring_spec["peak"]
		var phase: float = ring_spec["phase"]
		for i: int in segs + 1:
			var u := float(i) / float(segs)
			var ang := u * TAU
			var dir := Vector3(cos(ang), 0.0, sin(ang))
			var h := peak * (
				0.52
				+ 0.24 * sin(ang * 3.0 + phase)
				+ 0.16 * cos(ang * 7.0 - phase * 1.4)
				+ 0.10 * sin(ang * 13.0 + phase * 2.3)
				+ 0.06 * cos(ang * 23.0 - phase)
			)
			# Taller dramatic misty mountain peaks directly behind the northern waterfall gorge.
			h += peak * 0.32 * maxf(0.0, -sin(ang))
			st.set_uv(Vector2(u * 12.0, 0.0))
			st.add_vertex(dir * rad + Vector3.UP * base_y)
			st.set_uv(Vector2(u * 12.0, 1.0))
			st.add_vertex(dir * (rad + 14.0) + Vector3.UP * h)

		for i: int in segs:
			var a := vert_offset + i * 2
			var b := a + 1
			var c := a + 2
			var d := a + 3
			# Inward-facing winding toward the central valley.
			st.add_index(a)
			st.add_index(b)
			st.add_index(d)
			st.add_index(a)
			st.add_index(d)
			st.add_index(c)
		vert_offset += (segs + 1) * 2

	st.generate_normals()
	var mesh := st.commit()
	mesh.surface_set_material(0, _ridge_mat)

	var mi := MeshInstance3D.new()
	mi.name = "MountainRidges"
	mi.mesh = mesh
	mi.layers = JUNGLE_LAYER
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	add_child(mi)


# ---------------------------------------------------------------------------
# Transform AABB helper & clearance guard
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
		var corner: Vector3 = xform * corners[i]
		box = box.expand(corner)
	if pad > 0.0:
		box = box.grow(pad)
	return box


func _is_clear(world_aabb: AABB) -> bool:
	return not world_aabb.intersects(CLEARANCE_BOX.grow(CLEARANCE_MARGIN)) \
		and not world_aabb.intersects(RIVER_DECK.grow(CLEARANCE_MARGIN))


func _try_add(
	kind: String,
	xform: Transform3D,
	out_frames: Array[Transform3D],
	out_traits: PackedColorArray,
	traits: Color,
	pad := 0.25,
) -> bool:
	if not _kit_aabbs.has(kind):
		return false
	var world_aabb := _transformed_aabb(_kit_aabbs[kind], xform, pad)
	if not _is_clear(world_aabb):
		return false
	out_frames.append(xform)
	# Leaf shape varies between the tree and banana meshes sharing leaf_broad.
	if kind == "RainforestTree":
		traits.b = 1.0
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
	var gi := GeometryInstance3D.GI_MODE_STATIC if kind in ["CliffMain", "CliffButtress", "WaterfallLedgeA", "WaterfallLedgeB", "BoulderA", "BoulderB"] else GeometryInstance3D.GI_MODE_DISABLED

	# Split wide 360-degree exterior batches into angular octants around the
	# pavilion center so frustum culling skips off-screen canopy & rock sectors
	# in both the main pass and daytime directional shadow cascades.
	if frames.size() < 8:
		_add_multimesh(label, _kit_meshes[kind], frames, traits, shadow_mode, gi, low_detail_hide)
		return

	var split_rings := kind == "RainforestTree"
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
		if split_rings and dx * dx + dz * dz >= 48.0 * 48.0:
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
	mmi.layers = JUNGLE_LAYER
	mmi.cast_shadow = shadow_mode
	mmi.gi_mode = gi
	add_child(mmi)
	if low_detail_hide:
		_low_detail_nodes.append(mmi)


# ---------------------------------------------------------------------------
# Sculpted Basalt Cliffs, Asymmetric Waterfall Ledges, Boulders & River Stones
# ---------------------------------------------------------------------------

func _build_cliffs_and_rocks() -> void:
	var cliff_main_f: Array[Transform3D] = []
	var cliff_main_t := PackedColorArray()
	var buttress_f: Array[Transform3D] = []
	var buttress_t := PackedColorArray()
	var ledge_a_f: Array[Transform3D] = []
	var ledge_a_t := PackedColorArray()
	var ledge_b_f: Array[Transform3D] = []
	var ledge_b_t := PackedColorArray()
	var boulder_a_f: Array[Transform3D] = []
	var boulder_a_t := PackedColorArray()
	var boulder_b_f: Array[Transform3D] = []
	var boulder_b_t := PackedColorArray()
	var stone_f: Array[Transform3D] = []
	var stone_t := PackedColorArray()

	# Hero dark stratified volcanic basalt cliff amphitheatre directly across the plunge pool!
	_try_add(
		"CliffMain",
		_cliff_transform,
		cliff_main_f, cliff_main_t, Color(0.5, 0.5, 0.0, 1.0), 0.1,
	)

	# Asymmetric stepped wet basalt rock shoulders framing the dual waterfall streams (tucked into cliff,
	# NEVER impaling the falling water!).
	_try_add(
		"WaterfallLedgeA",
		_make_xform(Vector3(-8.4, 9.8, -30.4), 0.18, Vector3(1.15, 1.05, 1.05), 0.04, -0.05),
		ledge_a_f, ledge_a_t, Color(0.4, 0.5, 0.0, 1.0), 0.1,
	)
	_try_add(
		"WaterfallLedgeB",
		_make_xform(Vector3(-1.9, 10.4, -30.3), -0.14, Vector3(0.88, 1.12, 1.02), 0.02, 0.04),
		ledge_b_f, ledge_b_t, Color(0.5, 0.5, 0.0, 1.0), 0.1,
	)
	_try_add(
		"WaterfallLedgeB",
		_make_xform(Vector3(5.6, 1.4, -29.6), -0.42, Vector3(1.25, 1.05, 1.10), -0.03, 0.06),
		ledge_b_f, ledge_b_t, Color(0.6, 0.5, 0.0, 1.0), 0.1,
	)
	_try_add(
		"WaterfallLedgeA",
		_make_xform(Vector3(9.8, 8.8, -30.0), -0.35, Vector3(1.18, 1.02, 1.08), 0.0, 0.04),
		ledge_a_f, ledge_a_t, Color(0.5, 0.5, 0.0, 1.0), 0.1,
	)

	# Flanking volcanic basalt cliff buttresses wrapping the gorge left & right.
	var buttress_specs := [
		[Vector3(-17.8, -3.8, -31.8), 0.35, Vector3(1.15, 1.12, 1.05)],
		[Vector3(-27.2, -4.0, -30.4), 0.72, Vector3(1.28, 1.18, 1.15)],
		[Vector3(-38.0, -3.5, -32.2), 1.18, Vector3(1.38, 1.24, 1.25)],
		[Vector3(-51.0, -3.0, -34.5), 1.75, Vector3(1.45, 1.30, 1.32)],
		[Vector3(15.2, -3.8, -31.0), -0.32, Vector3(1.16, 1.14, 1.08)],
		[Vector3(25.4, -4.2, -27.2), -0.82, Vector3(1.26, 1.12, 1.18)],
		[Vector3(36.8, -4.0, -19.5), -1.28, Vector3(1.32, 1.08, 1.20)],
		[Vector3(44.5, -3.6, -5.5), -1.65, Vector3(1.28, 1.02, 1.15)],
		[Vector3(47.0, -3.4, 11.0), -1.95, Vector3(1.35, 1.08, 1.25)],
	]
	for spec: Array in buttress_specs:
		var pos: Vector3 = spec[0]
		var yaw: float = spec[1]
		var sc: Vector3 = spec[2]
		_try_add("CliffButtress", _make_xform(pos, yaw, sc), buttress_f, buttress_t, Color(0.5, 0.5, 0.0, 1.0), 0.1)

	# Talus at the foot of the cliff and mossy boulders along the river.
	var hero_boulders := [
		["BoulderA", Vector3(-9.5, -2.9, -27.3), 0.4, Vector3(2.35, 1.93, 1.65)],
		["BoulderB", Vector3(-6.8, -2.6, -27.8), 1.9, Vector3(1.16, 1.14, 1.38)],
		["BoulderB", Vector3(-7.9, -2.8, -25.9), 2.7, Vector3(1.26, 0.82, 1.15)],
		["BoulderA", Vector3(7.2, -2.9, -27.2), -0.7, Vector3(1.43, 1.44, 1.28)],
		["BoulderB", Vector3(6.1, -2.7, -26.1), 0.9, Vector3(1.16, 0.87, 1.09)],
		["BoulderA", Vector3(-8.5, -2.7, -13.9), 0.9, Vector3(1.45, 1.19, 1.16)],
		["BoulderB", Vector3(-6.8, -2.8, -13.0), 2.2, Vector3(0.94, 0.70, 0.77)],
		["BoulderA", Vector3(8.4, -2.6, -12.2), 1.5, Vector3(1.42, 0.89, 1.14)],
		["BoulderB", Vector3(6.9, -2.6, -11.9), 0.1, Vector3(0.74, 0.58, 0.74)],
		["BoulderA", Vector3(10.9, -2.9, -25.5), -0.3, Vector3(2.2, 2.1, 1.7)],
		["BoulderA", Vector3(-14.2, -2.8, -24.8), 1.7, Vector3(1.7, 1.4, 1.75)],
		["BoulderB", Vector3(-9.1, -2.7, -24.2), 1.3, Vector3(1.32, 0.87, 1.45)],
		["BoulderA", Vector3(-11.2, -2.9, -23.8), 0.6, Vector3(1.25, 1.05, 1.15)],
		["BoulderA", Vector3(9.6, -2.8, -23.4), -0.8, Vector3(1.18, 1.08, 1.10)],
		["BoulderA", Vector3(-14.6, -2.2, -14.2), 1.4, Vector3(1.12, 0.96, 1.05)],
		["BoulderA", Vector3(13.8, -2.2, -14.0), -1.2, Vector3(1.08, 0.92, 1.02)],
		["BoulderA", Vector3(22.2, -2.6, -6.5), 0.4, Vector3(1.15, 0.95, 1.10)],
		["BoulderB", Vector3(-8.4, -2.7, -12.6), 2.1, Vector3(0.95, 0.85, 0.90)],
		["BoulderB", Vector3(12.8, -2.7, -23.2), -0.5, Vector3(1.42, 1.15, 1.15)],
		["BoulderB", Vector3(4.8, -3.0, -25.4), 2.4, Vector3(1.12, 0.90, 1.02)],
		["BoulderB", Vector3(23.5, -2.7, 3.8), 1.7, Vector3(1.05, 0.88, 0.95)],
		["BoulderB", Vector3(25.2, -2.6, 13.5), -1.1, Vector3(1.18, 0.95, 1.05)],
	]
	for bspec: Array in hero_boulders:
		var bkind: String = bspec[0]
		var bpos: Vector3 = bspec[1]
		var byaw: float = bspec[2]
		var bsc: Vector3 = bspec[3]
		# Seat every hero & plunge-pool boulder firmly below terrain_height so none float over deep beds!
		if _kit_aabbs.has(bkind):
			var lb: AABB = _kit_aabbs[bkind]
			var bed_y := terrain_height(bpos.x, bpos.z)
			var target_top := bpos.y + lb.end.y * bsc.y
			var buried_bottom := bed_y - 0.38
			var base_now := bpos.y + lb.position.y * bsc.y
			if base_now > buried_bottom:
				var needed_sy := maxf(bsc.y, (target_top - buried_bottom) / maxf(lb.size.y, 0.2))
				bsc.y = needed_sy
				bpos.y = buried_bottom - lb.position.y * needed_sy
		if bkind == "BoulderA":
			_try_add(bkind, _make_xform(bpos, byaw, bsc), boulder_a_f, boulder_a_t, Color(0.5, 0.5, 0.0, 1.0), 0.1)
		else:
			_try_add(bkind, _make_xform(bpos, byaw, bsc), boulder_b_f, boulder_b_t, Color(0.5, 0.5, 0.0, 1.0), 0.1)

	# Scattered riverbank boulders & shallow submerged river stones (strictly outside waterfall cliff overhang!).
	for i: int in 42:
		var x := _rng.randf_range(-42.0, 38.0)
		var z := _rng.randf_range(-25.5, 26.0)
		var rv := _river_info(x, z)
		if rv.x < rv.y * 0.65 or rv.x > rv.y * 1.45:
			continue
		var ty := terrain_height(x, z)
		var sc := _rng.randf_range(0.55, 1.18)
		var yaw := _rng.randf_range(0.0, TAU)
		var kind := "BoulderA" if i % 3 == 0 else "BoulderB"
		var xf := _make_xform(Vector3(x, ty - 0.25 * sc, z), yaw, Vector3(sc, sc * _rng.randf_range(0.75, 1.05), sc * _rng.randf_range(0.85, 1.15)))
		if kind == "BoulderA":
			_try_add(kind, xf, boulder_a_f, boulder_a_t, Color(0.5, 0.5, 0.0, 1.0), 0.1)
		else:
			_try_add(kind, xf, boulder_b_f, boulder_b_t, Color(0.5, 0.5, 0.0, 1.0), 0.1)

	# Smooth submerged & shoreline river stones right in the foreground shallow emerald water!
	for i: int in 140:
		var x := _rng.randf_range(-28.0, 34.0)
		var z := _rng.randf_range(-24.5, 18.0)
		var rv := _river_info(x, z)
		if rv.x > rv.y * 1.25:
			continue
		var ty := terrain_height(x, z)
		if ty < RIVER_LEVEL - 2.6 or ty > RIVER_LEVEL + 0.65:
			continue
		var sc := _rng.randf_range(0.42, 1.22)
		var xf := _make_xform(
			Vector3(x, ty - 0.08 * sc, z),
			_rng.randf_range(0.0, TAU),
			Vector3(sc * _rng.randf_range(0.85, 1.25), sc * _rng.randf_range(0.65, 1.05), sc),
			_rng.randf_range(-0.14, 0.14),
			_rng.randf_range(-0.14, 0.14),
		)
		_try_add("RiverStone", xf, stone_f, stone_t, Color(0.5, 0.5, 0.0, 1.0), 0.05)

	_commit_batch("CliffMainBatch", "CliffMain", cliff_main_f, cliff_main_t, true, false)
	_commit_batch("CliffButtressBatch", "CliffButtress", buttress_f, buttress_t, true, false)
	_commit_batch("WaterfallLedgeABatch", "WaterfallLedgeA", ledge_a_f, ledge_a_t, true, false)
	_commit_batch("WaterfallLedgeBBatch", "WaterfallLedgeB", ledge_b_f, ledge_b_t, true, false)
	_commit_batch("BoulderABatch", "BoulderA", boulder_a_f, boulder_a_t, true, false)
	_commit_batch("BoulderBBatch", "BoulderB", boulder_b_f, boulder_b_t, true, false)
	_commit_batch("RiverStoneBatch", "RiverStone", stone_f, stone_t, false, true)


# ---------------------------------------------------------------------------
# Organic Dual-Stream Asymmetric Cascading Waterfall
# ---------------------------------------------------------------------------

func _build_waterfall_ribbon(
	label: String,
	top_center: Vector3,
	bottom_center: Vector3,
	top_width: float,
	bottom_width: float,
	bulge: float,
	mat: ShaderMaterial,
) -> void:
	var cols := 38
	var rows := 48
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	var min_p := Vector3(1e9, 1e9, 1e9)
	var max_p := Vector3(-1e9, -1e9, -1e9)

	for r: int in rows + 1:
		var v := float(r) / float(rows)
		# Gravity parabolic arc: water shoots forward off the basalt crest, then accelerates down.
		var y := lerpf(top_center.y, bottom_center.y, v * v)
		var z := lerpf(top_center.z, bottom_center.z, v) + bulge * v * (1.0 - v)
		var x_mid := lerpf(top_center.x, bottom_center.x, v) + 0.18 * sin(v * TAU + top_center.x)
		var w := lerpf(top_width, bottom_width, pow(v, 0.85))
		for c: int in cols + 1:
			var u := float(c) / float(cols)
			var s := u * 2.0 - 1.0
			# Convex cylindrical stream cross-section so water looks voluminous from oblique angles.
			var z_curve := 0.42 * (1.0 - s * s) * (0.45 + 0.55 * sin(v * PI))
			# Separate the channels as they leave the lip and fan into spray.
			var groove := sin(u * 28.0 + top_center.x) + 0.45 * sin(u * 51.0)
			var fan := smoothstep(0.72, 1.0, v) * 0.22
			var pos := Vector3(x_mid + s * w * (0.5 + fan), y, z + z_curve + groove * (0.08 + fan))
			min_p = min_p.min(pos)
			max_p = max_p.max(pos)
			st.set_uv(Vector2(u, v))
			st.add_vertex(pos)

	var stride := cols + 1
	for r: int in rows:
		for c: int in cols:
			var a := r * stride + c
			var b := a + 1
			var d := a + stride + 1
			var e := a + stride
			st.add_index(a)
			st.add_index(b)
			st.add_index(d)
			st.add_index(a)
			st.add_index(d)
			st.add_index(e)

	st.generate_normals()
	var mesh := st.commit()
	mesh.surface_set_material(0, mat)

	var mi := MeshInstance3D.new()
	mi.name = label
	mi.mesh = mesh
	mi.layers = JUNGLE_LAYER
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	add_child(mi)
	_placed_bounds.append({"kind": label, "aabb": AABB(min_p, max_p - min_p)})


func _build_waterfall() -> void:
	# Organic dual-stream asymmetric waterfall matching the reference image:
	# 1. Fuller main cascade on the right-center pouring smoothly over the upper basalt notch.
	_build_waterfall_ribbon(
		"WaterfallMainCore",
		Vector3(0.85, 11.4, -30.2),
		Vector3(0.75, RIVER_LEVEL - 0.15, -26.8),
		2.55, 4.45, 0.85,
		_waterfall_main_mat,
	)
	# Overlapping frothy outer spray veil slightly in front for volumetric aerated depth.
	_build_waterfall_ribbon(
		"WaterfallMainVeil",
		Vector3(0.95, 11.2, -29.85),
		Vector3(0.88, RIVER_LEVEL - 0.1, -26.35),
		2.75, 5.85, 1.02,
		_waterfall_side_mat,
	)
	# 2. Thinner graceful asymmetric side cascade to the left, separated by the mossy basalt crag.
	_build_waterfall_ribbon(
		"WaterfallSideStream",
		Vector3(-4.65, 11.6, -30.3),
		Vector3(-4.55, RIVER_LEVEL - 0.15, -27.4),
		1.05, 1.85, 0.65,
		_waterfall_side_mat,
	)
	# Secondary mossy trickle sliding down the right flank of the main chute.
	_build_waterfall_ribbon(
		"WaterfallLedgeSpill",
		Vector3(2.85, 9.8, -29.9),
		Vector3(3.15, RIVER_LEVEL - 0.1, -27.1),
		0.65, 1.45, 0.45,
		_waterfall_side_mat,
	)


# ---------------------------------------------------------------------------
# Dense 360-degree Individual-Leaf Tropical Rainforest Flora
# ---------------------------------------------------------------------------

func _build_flora() -> void:
	var tree_f: Array[Transform3D] = []
	var tree_t := PackedColorArray()
	var palm_f: Array[Transform3D] = []
	var palm_t := PackedColorArray()
	var banana_f: Array[Transform3D] = []
	var banana_t := PackedColorArray()
	var fern_f: Array[Transform3D] = []
	var fern_t := PackedColorArray()
	var bamboo_f: Array[Transform3D] = []
	var bamboo_t := PackedColorArray()
	var vine_f: Array[Transform3D] = []
	var vine_t := PackedColorArray()

	# 1. Staggered organic hanging liana vine curtains draping over cliff overhangs (NO flat hedge!).
	var vine_specs := [
		[Vector3(-12.2, 12.1, -28.5), 0.15, Vector3(1.15, 1.42, 1.0)],
		[Vector3(-8.4, 11.3, -28.8), -0.10, Vector3(1.05, 1.55, 1.0)],
		[Vector3(-2.1, 10.6, -28.9), 0.06, Vector3(0.78, 1.08, 1.0)],
		[Vector3(6.2, 11.8, -28.6), 0.18, Vector3(1.02, 1.25, 1.0)],
		[Vector3(10.8, 10.9, -28.4), -0.22, Vector3(1.18, 1.38, 1.0)],
		[Vector3(-17.4, 11.4, -28.0), 0.34, Vector3(1.10, 1.30, 1.0)],
		[Vector3(15.4, 11.6, -27.5), -0.40, Vector3(1.15, 1.22, 1.0)],
	]
	for vs: Array in vine_specs:
		var pos: Vector3 = vs[0]
		var yaw: float = vs[1]
		var sc: Vector3 = vs[2]
		_try_add(
			"HangingVine",
			_make_xform(pos, yaw, sc),
			vine_f, vine_t,
			Color(_rng.randf(), _rng.randf(), 0.0, 1.0),
			0.25,
		)

	# 2. Hero framing flora strictly grounded on dry mossy banks or cliff rock shelves (NEVER in water!).
	# Positioned on the left/right bank promontories (Z <= -12.4) so lush ferns & banana leaves
	# frame the pavilion view cleanly while staying 100% outside CLEARANCE_BOX (Z <= -8.5)!
	var bank_ferns := [
		[-13.4, -12.6, 0.4, 1.48],
		[-17.2, -13.8, 1.9, 1.56],
		[-11.2, -12.2, 2.8, 1.08],
		[-21.2, -12.6, 0.9, 1.32],
		[12.0, -12.4, -0.9, 1.18],
		[16.2, -13.4, 1.6, 1.38],
		[21.4, -9.8, 2.4, 1.24],
		[22.4, 9.6, -1.4, 1.28],
		[-25.8, -12.8, 2.1, 1.32],
	]
	for bf: Array in bank_ferns:
		var bx: float = bf[0]
		var bz: float = bf[1]
		var byaw: float = bf[2]
		var bsc: float = bf[3]
		var by := terrain_height(bx, bz)
		if by < RIVER_LEVEL + 0.35:
			continue
		_try_add(
			"TreeFern",
			_make_xform(Vector3(bx, by - 0.18, bz), byaw, Vector3.ONE * bsc),
			fern_f, fern_t,
			Color(_rng.randf(), _rng.randf(), 0.0, 1.0),
			0.30,
		)
	# Cliff-top & rock-shelf ferns tucked firmly onto real upward-facing volcanic basalt ledges.
	var cliff_ferns := [
		[Vector3(-8.2, 10.9, -30.2), 0.3, 1.12],
		[Vector3(-1.8, 11.2, -30.1), 1.4, 0.96],
		[Vector3(9.5, 9.9, -29.8), -0.6, 1.10],
		[Vector3(-12.6, 12.2, -31.8), 0.8, 1.38],
		[Vector3(4.6, 12.4, -31.8), 2.1, 1.32],
		[Vector3(12.2, 12.0, -31.5), -1.1, 1.35],
	]
	for cf: Array in cliff_ferns:
		var cpos: Vector3 = cf[0]
		var cyaw: float = cf[1]
		var csc: float = cf[2]
		_try_add(
			"TreeFern",
			_make_xform(cpos, cyaw, Vector3.ONE * csc),
			fern_f, fern_t,
			Color(_rng.randf(), _rng.randf(), 0.0, 1.0),
			0.30,
		)

	# Broad-leaf banana palms strictly seated on dry mossy promontories & banks!
	var bank_bananas := [
		[14.2, -13.6, -0.6, 1.38],
		[17.8, -14.2, 1.2, 1.45],
		[22.4, -4.5, 2.3, 1.34],
		[22.8, 5.2, -1.1, 1.30],
		[-15.8, -14.2, 0.8, 1.38],
		[-19.6, -13.2, 2.1, 1.44],
		[-12.0, 12.4, 0.5, 1.28],
		[8.6, 12.8, -1.4, 1.30],
		[-4.2, 13.2, 1.8, 1.25],
	]
	for bb: Array in bank_bananas:
		var bx: float = bb[0]
		var bz: float = bb[1]
		var byaw: float = bb[2]
		var bsc: float = bb[3]
		var by := terrain_height(bx, bz)
		if by < RIVER_LEVEL + 0.35:
			continue
		_try_add(
			"BananaPalm",
			_make_xform(Vector3(bx, by - 0.18, bz), byaw, Vector3.ONE * bsc),
			banana_f, banana_t,
			Color(_rng.randf(), _rng.randf(), 0.0, 1.0),
			0.30,
		)
	# Lush banana clumps crowning the cliff rim right behind the basalt ledges.
	var rim_bananas := [
		[Vector3(-11.2, 11.8, -32.6), 0.4, 1.35],
		[Vector3(-2.6, 11.6, -33.2), 1.9, 1.25],
		[Vector3(6.8, 11.8, -32.8), -0.8, 1.38],
		[Vector3(14.5, 11.2, -32.2), 2.4, 1.32],
	]
	for rb: Array in rim_bananas:
		var rpos: Vector3 = rb[0]
		var ryaw: float = rb[1]
		var rsc: float = rb[2]
		_try_add(
			"BananaPalm",
			_make_xform(rpos, ryaw, Vector3.ONE * rsc),
			banana_f, banana_t,
			Color(_rng.randf(), _rng.randf(), 0.0, 1.0),
			0.30,
		)

	# 3. Dense multi-tiered sunlit rainforest canopy crowning the top of the basalt waterfall cliff!
	# Mix tall emergent crowns + lower sunken sub-canopy crowns so foliage fills the gorge rim completely.
	var cliff_top_trees := [
		[Vector3(-16.5, 11.4, -35.8), 0.7, 1.24],
		[Vector3(-11.0, 8.6, -36.0), 1.8, 1.12],
		[Vector3(-6.8, 11.8, -36.8), 2.5, 1.34],
		[Vector3(-1.4, 8.8, -37.2), 4.1, 1.18],
		[Vector3(0.8, 11.6, -38.2), 3.6, 1.40],
		[Vector3(5.6, 8.5, -36.4), 0.9, 1.14],
		[Vector3(8.5, 11.8, -36.5), 1.4, 1.32],
		[Vector3(14.8, 11.2, -35.0), 4.8, 1.26],
		[Vector3(19.5, 8.2, -33.8), 2.2, 1.15],
		[Vector3(-23.0, 10.6, -36.2), 5.2, 1.38],
		[Vector3(24.5, 10.2, -32.5), 2.9, 1.34],
		[Vector3(-8.5, 12.6, -44.2), 1.1, 1.58],
		[Vector3(1.5, 12.8, -45.5), 3.8, 1.62],
		[Vector3(11.5, 12.6, -44.8), 0.3, 1.54],
		[Vector3(-18.5, 12.8, -45.0), 2.7, 1.50],
	]
	for ct: Array in cliff_top_trees:
		var pos: Vector3 = ct[0]
		var yaw: float = ct[1]
		var sc: float = ct[2]
		# Ground every cliff-top tree solidly onto terrain/cliff height so none float above steep flanks!
		var ty := terrain_height(pos.x, pos.z)
		if absf(pos.x) > 15.0 or pos.z > -34.5:
			pos.y = minf(pos.y, ty - 0.75)
		else:
			pos.y = minf(pos.y, maxf(ty - 0.65, 11.8))
		_try_add(
			"RainforestTree",
			_make_xform(pos, yaw, Vector3.ONE * sc),
			tree_f, tree_t,
			Color(_rng.randf(), _rng.randf(), 0.0, 1.0),
			0.35,
		)

	# 4. Sweeping bamboo clumps strictly grounded on dry mossy banks!
	var hero_bamboo := [
		[35.2, -12.5, 0.6, 1.24],
		[38.4, -3.5, 2.2, 1.28],
		[40.5, 8.2, 1.3, 1.25],
		[22.8, 13.8, 3.9, 1.18],
		[-25.5, -11.4, 0.9, 1.26],
		[-34.2, -4.5, 2.7, 1.22],
		[-22.0, 14.6, 4.4, 1.22],
		[8.5, 15.4, 1.8, 1.18],
	]
	for bm: Array in hero_bamboo:
		var bx: float = bm[0]
		var bz: float = bm[1]
		var byaw: float = bm[2]
		var bsc: float = bm[3]
		var by := terrain_height(bx, bz)
		if by < RIVER_LEVEL + 0.30:
			continue
		_try_add(
			"BambooClump",
			_make_xform(Vector3(bx, by - 0.16, bz), byaw, Vector3.ONE * bsc),
			bamboo_f, bamboo_t,
			Color(_rng.randf(), _rng.randf(), 0.0, 1.0),
			0.35,
		)

	# 5. Graceful arching coconut/areca palms strictly seated on dry riverbanks & cliff shoulders!
	var hero_palms := [
		[-21.2, -12.0, -0.35, 1.18],
		[21.6, -11.6, 2.75, 1.16],
		[23.2, -1.5, 2.95, 1.14],
		[23.6, 10.6, 2.35, 1.12],
		[-28.5, -10.5, -0.75, 1.20],
		[-36.5, 2.5, 0.40, 1.22],
		[-14.5, 15.5, 1.45, 1.18],
		[2.5, 16.2, 1.80, 1.15],
		[16.8, 15.8, 2.15, 1.20],
	]
	for hp: Array in hero_palms:
		var px: float = hp[0]
		var pz: float = hp[1]
		var pyaw: float = hp[2]
		var psc: float = hp[3]
		var py := terrain_height(px, pz)
		if py < RIVER_LEVEL + 0.30:
			continue
		_try_add(
			"JunglePalm",
			_make_xform(Vector3(px, py - 0.18, pz), pyaw, Vector3.ONE * psc),
			palm_f, palm_t,
			Color(_rng.randf(), _rng.randf(), 0.0, 1.0),
			0.35,
		)
	# Palms crowning the cliff rim flanks.
	for rp: Array in [
		[Vector3(-12.5, 12.2, -34.5), 0.15, 1.10],
		[Vector3(12.8, 12.2, -34.0), -0.25, 1.12],
	]:
		var rpos: Vector3 = rp[0]
		var ryaw: float = rp[1]
		var rsc: float = rp[2]
		_try_add(
			"JunglePalm",
			_make_xform(rpos, ryaw, Vector3.ONE * rsc),
			palm_f, palm_t,
			Color(_rng.randf(), _rng.randf(), 0.0, 1.0),
			0.35,
		)

	# 6. Full 360-degree dense multi-layered rainforest canopy surround!
	# Inner & outer rings wrapping completely around north, east, south, and west.
	for ring_idx: int in 2:
		var count := 48 if ring_idx == 0 else 64
		var r_min := 26.0 if ring_idx == 0 else 48.0
		var r_max := 46.0 if ring_idx == 0 else 88.0
		for i: int in count:
			var ang := (float(i) + _rng.randf_range(-0.35, 0.35)) / float(count) * TAU
			var rad := _rng.randf_range(r_min, r_max)
			var x := -6.0 + cos(ang) * rad * 1.15
			var z := sin(ang) * rad * 0.92
			# Keep the waterfall sightline over the plunge pool clear so the falls stay the hero!
			if z < -10.0 and z > -32.0 and absf(x + 1.0) < 16.5:
				continue
			var rv := _river_info(x, z)
			if rv.x < rv.y * 0.92:
				continue
			var y := terrain_height(x, z)
			if y < RIVER_LEVEL + 0.35:
				continue
			# Avoid steep cliff drop-offs so buttress roots never float on gorge walls.
			var slope_x := absf(terrain_height(x + 2.2, z) - terrain_height(x - 2.2, z))
			var slope_z := absf(terrain_height(x, z + 2.2) - terrain_height(x, z - 2.2))
			if slope_x > 2.4 or slope_z > 2.4:
				continue
			var roll := _rng.randf()
			var yaw := _rng.randf_range(0.0, TAU)
			var traits := Color(_rng.randf(), _rng.randf(), 0.0, 1.0)
			if roll < 0.62:
				var sc := _rng.randf_range(0.95, 1.55)
				_try_add("RainforestTree", _make_xform(Vector3(x, y - 0.80, z), yaw, Vector3.ONE * sc), tree_f, tree_t, traits, 0.40)
			elif roll < 0.82:
				var sc := _rng.randf_range(0.90, 1.32)
				_try_add("JunglePalm", _make_xform(Vector3(x, y - 0.25, z), yaw, Vector3.ONE * sc), palm_f, palm_t, traits, 0.35)
			else:
				var sc := _rng.randf_range(0.90, 1.30)
				_try_add("BambooClump", _make_xform(Vector3(x, y - 0.25, z), yaw, Vector3.ONE * sc), bamboo_f, bamboo_t, traits, 0.35)

	# Lush understory ferns & banana clumps carpeting banks & forest floor 360 degrees.
	for i: int in 96:
		var ang := (float(i) + _rng.randf_range(-0.4, 0.4)) / 96.0 * TAU
		var rad := _rng.randf_range(13.5, 42.0)
		var x := -6.0 + cos(ang) * rad * 1.25
		var z := sin(ang) * rad * 0.90
		var rv := _river_info(x, z)
		if rv.x < rv.y * 0.95:
			continue
		var y := terrain_height(x, z)
		if y < RIVER_LEVEL + 0.25:
			continue
		var yaw := _rng.randf_range(0.0, TAU)
		var traits := Color(_rng.randf(), _rng.randf(), 0.0, 1.0)
		if i % 2 == 0:
			var sc := _rng.randf_range(0.82, 1.38)
			_try_add("TreeFern", _make_xform(Vector3(x, y - 0.12, z), yaw, Vector3.ONE * sc), fern_f, fern_t, traits, 0.30)
		else:
			var sc := _rng.randf_range(0.85, 1.32)
			_try_add("BananaPalm", _make_xform(Vector3(x, y - 0.15, z), yaw, Vector3.ONE * sc), banana_f, banana_t, traits, 0.30)

	# Fill the notch behind the lip without shifting the valley's placement sequence.
	for root: Vector3 in [Vector3(-0.3, 9.6, -34.2), Vector3(2.7, 10.1, -34.5), Vector3(-4.1, 10.2, -34.6)]:
		_try_add("BananaPalm", _make_xform(root, root.x, Vector3.ONE * 1.12),
				banana_f, banana_t, Color(0.32, 0.56, 0.0, 1.0))
	_try_add("TreeFern", _make_xform(Vector3(1.95, 10.25, -32.8), -0.8, Vector3.ONE * 1.31),
			fern_f, fern_t, Color(0.61, 0.48, 0.0, 1.0))

	# Small plants rooted in the moss pockets of the river boulders.
	for root: Vector3 in [Vector3(-8.5, -0.89, -13.9), Vector3(8.4, -1.24, -12.2),
			Vector3(10.9, 0.32, -25.5), Vector3(-14.2, -0.79, -24.8)]:
		_try_add("BananaPalm", _make_xform(root, root.x, Vector3.ONE * 0.86),
				banana_f, banana_t, Color(0.24, 0.64, 0.0, 1.0))
		_try_add("TreeFern", _make_xform(root + Vector3(0.62, -0.24, 0.3), root.z, Vector3.ONE * 0.68),
				fern_f, fern_t, Color(0.72, 0.34, 0.0, 1.0))

	_try_add("JunglePalm", _make_xform(Vector3(-14.1, -1.21, -24.8), 0.55, Vector3.ONE * 1.04, 0.18, -0.18),
			palm_f, palm_t, Color(0.36, 0.48, 0.0, 1.0))
	_try_add("BananaPalm", _make_xform(Vector3(11.5, -0.15, -25.3), 2.14, Vector3.ONE * 1.46, 0.14, 0.22),
			banana_f, banana_t, Color(0.68, 0.72, 0.0, 1.0))
	for root: Vector3 in [Vector3(9.6, -1.26, -23.4), Vector3(7.2, -0.82, -27.2),
			Vector3(-9.5, 0.04, -27.3), Vector3(-6.8, -1.34, -27.8), Vector3(6.9, -1.99, -11.9)]:
		_try_add("TreeFern", _make_xform(root, root.z, Vector3.ONE * 0.82, 0.21, 0.22),
				fern_f, fern_t, Color(0.83, 0.67, 0.0, 1.0))
	_plant_shelves(fern_f, fern_t, vine_f, vine_t, banana_f, banana_t)
	_commit_batch("RainforestTrees", "RainforestTree", tree_f, tree_t, true, false)
	_commit_batch("JunglePalms", "JunglePalm", palm_f, palm_t, true, false)
	_commit_batch("BananaPalms", "BananaPalm", banana_f, banana_t, true, false)
	_commit_batch("TreeFerns", "TreeFern", fern_f, fern_t, true, true)
	_commit_batch("BambooClumps", "BambooClump", bamboo_f, bamboo_t, true, false)
	_commit_batch("HangingVines", "HangingVine", vine_f, vine_t, false, true)


# Use the actual basalt triangles so roots follow the broken ledges. Keep
# this seed independent of the remaining valley, mist and firefly placement.
func _plant_shelves(
	ferns: Array[Transform3D], fern_traits: PackedColorArray,
	vines: Array[Transform3D], vine_traits: PackedColorArray,
	palms: Array[Transform3D], palm_traits: PackedColorArray,
) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 4592
	var faces := _kit_meshes["CliffMain"].get_faces()
	for i in range(0, faces.size(), 3):
		var normal := (faces[i + 2] - faces[i]).cross(faces[i + 1] - faces[i]).normalized()
		if normal.y < 0.38 or rng.randf() > 0.32:
			continue
		var center := (faces[i] + faces[i + 1] + faces[i + 2]) / 3.0
		var root := _cliff_transform * center
		if root.z < -31.0 or root.y < RIVER_LEVEL + 1.95:
			continue
		if (-6.0 < root.x and root.x < -3.6) or (-1.3 < root.x and root.x < 3.8):
			continue
		var size := rng.randf_range(0.24, 0.78)
		var traits := Color(rng.randf(), rng.randf(), 0.0, 1.0)
		var yaw := rng.randf_range(-PI, PI)
		# Sink roots into the facet, including at the edge of an overhang.
		var anchor := root - _cliff_transform.basis * normal * 0.15
		var xf := _make_xform(anchor, yaw, Vector3.ONE * size, 0.27, 0.12)
		if rng.randf() < 0.66:
			_try_add("TreeFern", xf, ferns, fern_traits, traits)
		else:
			_try_add("BananaPalm", xf, palms, palm_traits, traits)
		if root.y > 3.2 and rng.randf() < 0.21:
			var scale_vec := Vector3(0.7, rng.randf_range(0.44, 1.24), 0.8)
			_try_add("HangingVine", _make_xform(root, yaw, scale_vec, -0.16), vines, vine_traits, traits)


# ---------------------------------------------------------------------------
# Volumetric Soft-Depth Waterfall Mist & Valley Fog Plumes
# ---------------------------------------------------------------------------

# The spray shares the mist material. Flight time follows the sampled
# height, so all droplets fall at the same acceleration.
func _add_spray(frames: Array[Transform3D], traits: PackedColorArray) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 3951
	for i in 620:
		var side := i < 115
		var center := SIDE_PLUNGE_POS if side else PLUNGE_POS + Vector2(0.46, 0.0)
		var span := 0.58 if side else 2.15
		var offset := rng.randf_range(-span, span)
		var pos := Vector3(center.x + offset, RIVER_LEVEL, center.y + rng.randf_range(0.0, 1.1))
		var rise := rng.randf_range(0.24, 1.42) * minf(span, 1.0)
		var size := rng.randf_range(0.035, 0.24)
		var box := AABB(pos - Vector3(2.5, 0.6, 2.5), Vector3(5.0, rise + 1.2, 5.0))
		if not _is_clear(box):
			continue
		frames.append(Transform3D(Basis.IDENTITY.scaled(Vector3.ONE * size), pos))
		traits.append(Color(rng.randf(), sqrt(9.81 / (8.0 * rise)), rise, rng.randf_range(0.38, 0.74)))
		_placed_bounds.append({"kind": "Spray", "aabb": box})


func _build_mist() -> void:
	var quad := QuadMesh.new()
	quad.size = Vector2(2.0, 2.0)
	quad.surface_set_material(0, _mist_mat)

	var frames: Array[Transform3D] = []
	var traits := PackedColorArray()

	# Plunge-pool spray & delicate sunlit rising mist hugging the base of the main & side waterfalls!
	for i: int in 26:
		var side := i < 8
		var center := SIDE_PLUNGE_POS if side else PLUNGE_POS
		var spread := 2.2 if side else 4.2
		var pos := Vector3(
			center.x + _rng.randf_range(-spread, spread),
			RIVER_LEVEL + _rng.randf_range(0.15, 1.35),
			center.y + _rng.randf_range(-0.5, 2.8),
		)
		var size := _rng.randf_range(1.9, 3.8)
		var rise := _rng.randf_range(1.6, 3.2)
		var xform := Transform3D(Basis.IDENTITY.scaled(Vector3(size, size, size)), pos)
		var half := size * 1.30 + 0.80
		var box := AABB(pos - Vector3(half, size * 1.30, half), Vector3(half * 2.0, size * 2.60 + rise, half * 2.0))
		if not _is_clear(box):
			continue
		frames.append(xform)
		traits.append(Color(_rng.randf(), _rng.randf_range(0.07, 0.14), rise, _rng.randf_range(0.06, 0.11)))
		_placed_bounds.append({"kind": "MistPlume", "aabb": box})

	# Subtle elevated canyon haze drifting gently through the upper gorge trees behind the falls.
	for i: int in 10:
		var pos := Vector3(
			_rng.randf_range(-22.0, 20.0),
			_rng.randf_range(7.5, 13.5),
			_rng.randf_range(-35.0, -30.0),
		)
		var size := _rng.randf_range(5.0, 8.2)
		var rise := _rng.randf_range(1.8, 3.4)
		var xform := Transform3D(Basis.IDENTITY.scaled(Vector3(size, size * 0.72, size)), pos)
		var half := size * 1.30 + 0.80
		var box := AABB(pos - Vector3(half, size * 1.30, half), Vector3(half * 2.0, size * 2.60 + rise, half * 2.0))
		if not _is_clear(box):
			continue
		frames.append(xform)
		traits.append(Color(_rng.randf(), _rng.randf_range(0.035, 0.07), rise, _rng.randf_range(0.04, 0.08)))
		_placed_bounds.append({"kind": "MistPlume", "aabb": box})

	_add_spray(frames, traits)
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.mesh = quad
	mm.instance_count = frames.size()
	for i: int in frames.size():
		mm.set_instance_transform(i, frames[i])
		mm.set_instance_custom_data(i, traits[i])

	var mmi := MultiMeshInstance3D.new()
	mmi.name = "WaterfallMist"
	mmi.multimesh = mm
	mmi.layers = JUNGLE_LAYER
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mmi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	add_child(mmi)


# ---------------------------------------------------------------------------
# Subtle Dusk/Night Warm Golden Riverbank Fireflies
# ---------------------------------------------------------------------------

func _build_fireflies() -> void:
	var quad := QuadMesh.new()
	quad.size = Vector2(1.0, 1.0)
	quad.surface_set_material(0, _fireflies_mat)

	var frames: Array[Transform3D] = []
	var traits := PackedColorArray()

	for i: int in 240:
		var x := _rng.randf_range(-38.0, 42.0)
		var z := _rng.randf_range(-32.0, 26.0)
		var rv := _river_info(x, z)
		if rv.x < rv.y * 0.55 or rv.x > rv.y * 2.15:
			continue
		var ground := maxf(terrain_height(x, z), RIVER_LEVEL + 0.15)
		var pos := Vector3(x, ground + _rng.randf_range(0.55, 3.4), z)
		var amp := _rng.randf_range(0.18, 0.38)
		var size := _rng.randf_range(0.14, 0.24)
		var pad := amp + size + 0.25
		var box := AABB(pos - Vector3.ONE * pad, Vector3.ONE * (pad * 2.0))
		if not _is_clear(box):
			continue
		frames.append(Transform3D(Basis.IDENTITY.scaled(Vector3.ONE * size), pos))
		traits.append(Color(_rng.randf(), _rng.randf_range(0.75, 1.65), minf(amp, FIREFLY_MAX_DRIFT), _rng.randf()))
		_placed_bounds.append({"kind": "Firefly", "aabb": box})
		if frames.size() >= 72:
			break

	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.mesh = quad
	mm.instance_count = frames.size()
	for i: int in frames.size():
		mm.set_instance_transform(i, frames[i])
		mm.set_instance_custom_data(i, traits[i])

	var mmi := MultiMeshInstance3D.new()
	mmi.name = "RiverFireflies"
	mmi.multimesh = mm
	mmi.layers = JUNGLE_LAYER
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mmi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	add_child(mmi)
	_low_detail_nodes.append(mmi)
