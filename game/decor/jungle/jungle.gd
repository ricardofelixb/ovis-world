extends Node3D

# Exterior visibility layer matching District; interior mirrors skip this bit.
const JUNGLE_LAYER := 1 << 5
const SEED := 531741
const RIVER_LEVEL := -2.2
const WATERFALL_ORIGIN := Vector3(-1.0, RIVER_LEVEL, -30.0)
const WATERFALL_HEIGHT := 16.0

# Keep the pavilion volume strictly free of terrain, cliffs, rocks, trunks, crowns, and ferns.
const CLEARANCE_MIN := Vector3(-30.0, -1.0, -8.5)
const CLEARANCE_MAX := Vector3(18.0, 12.0, 8.5)
const CLEARANCE_BOX := AABB(CLEARANCE_MIN, CLEARANCE_MAX - CLEARANCE_MIN)
const CLEARANCE_MARGIN := 0.35

# Conservative local-space AABBs matching each procedural mesh + wind sway envelope.
const CANOPY_TRUNK_LOCAL_AABB := AABB(Vector3(-1.95, 0.0, -1.95), Vector3(3.90, 1.02, 3.90))
const CANOPY_CROWN_LOCAL_AABB := AABB(Vector3(-1.22, -0.42, -1.22), Vector3(2.44, 1.14, 2.44))
const PALM_TRUNK_LOCAL_AABB := AABB(Vector3(-1.45, 0.0, -1.45), Vector3(2.90, 1.02, 10.90))
const PALM_CROWN_LOCAL_AABB := AABB(Vector3(-1.70, -0.62, -1.70), Vector3(3.40, 1.24, 3.40))
const FERN_LOCAL_AABB := AABB(Vector3(-1.12, -0.05, -1.12), Vector3(2.24, 0.85, 2.24))
const ROCK_LOCAL_AABB := AABB(Vector3(-1.22, -0.82, -1.22), Vector3(2.44, 1.64, 2.44))
const STEP_STONE_LOCAL_AABB := AABB(Vector3(-1.05, -0.36, -1.05), Vector3(2.10, 0.52, 2.10))

# INSTANCE_CUSTOM.x material kinds shared with jungle.gdshader.
enum { KIND_TERRAIN, KIND_TRUNK, KIND_CANOPY, KIND_PALM_FROND, KIND_FERN, KIND_ROCK }

# River canyon centerline control points: (x, z, half_width).
# Winds past the pavilion's north sightline (Z ~ -11..-28) and bends down the east flank.
const RIVER_CONTROL: Array[Vector3] = [
	Vector3(-155.0, -15.5, 8.2),
	Vector3(-115.0, -17.0, 7.8),
	Vector3(-78.0, -16.2, 7.4),
	Vector3(-48.0, -17.8, 7.2),
	Vector3(-32.0, -18.8, 7.1),
	Vector3(-18.0, -19.4, 7.4),
	Vector3(-8.0, -20.6, 8.2),
	Vector3(-1.0, -21.2, 9.0),
	Vector3(7.0, -20.0, 8.2),
	Vector3(16.0, -18.0, 7.2),
	Vector3(24.0, -13.6, 6.8),
	Vector3(29.8, -6.0, 6.5),
	Vector3(32.2, 3.8, 6.6),
	Vector3(30.4, 14.5, 6.8),
	Vector3(24.8, 29.0, 7.3),
	Vector3(18.2, 50.0, 7.8),
	Vector3(14.5, 82.0, 8.6),
	Vector3(20.0, 130.0, 9.6),
]

const PLUNGE_CENTER := Vector2(-1.0, -26.8)

var _jungle_mat := ShaderMaterial.new()
var _water_mat := ShaderMaterial.new()
var _waterfall_mat := ShaderMaterial.new()
var _mist_mat := ShaderMaterial.new()
var _firefly_mat := ShaderMaterial.new()
var _materials: Array[ShaderMaterial] = []

var _rng := RandomNumberGenerator.new()
var _hour := 14.0
var _rain := 0.0
var _cloud := 0.0
var _sun_direction := Vector3.ZERO
var _reduce_flashes := false
var _reduced_motion := false
var _low_detail := false
var _daylight := 1.0
var _dusk := 0.0
var _firefly_glow := 0.0

# Nodes whose visibility responds to graphics preset / reduced motion / time.
var _undergrowth_batch: MultiMeshInstance3D
var _mist_extra_batch: MultiMeshInstance3D
var _fireflies_batch: MultiMeshInstance3D

# Deterministic CPU-side placement records (also queryable under headless dummy renderer).
var _canopy_positions := PackedVector3Array()
var _palm_positions := PackedVector3Array()
var _rock_positions := PackedVector3Array()
var _firefly_positions := PackedVector3Array()
var _obstacle_bounds: Array[AABB] = []
var _crown_bounds: Array[AABB] = []
var _fern_bounds: Array[AABB] = []
var _river_obstacles: Array[Vector4] = [] # (x, z, radius, strength) for water foam
var _terrain_max_y_in_clearance := -999.0
var _batch_counts: Dictionary[String, int] = {}


func _init() -> void:
	_jungle_mat.shader = preload("jungle.gdshader")
	_water_mat.shader = preload("water.gdshader")
	_waterfall_mat.shader = preload("waterfall.gdshader")
	_mist_mat.shader = preload("mist.gdshader")
	_firefly_mat.shader = preload("fireflies.gdshader")
	_materials = [_jungle_mat, _water_mat, _waterfall_mat, _mist_mat, _firefly_mat]
	_sync_atmosphere()


func _ready() -> void:
	_rng.seed = SEED
	_canopy_positions.clear()
	_palm_positions.clear()
	_rock_positions.clear()
	_firefly_positions.clear()
	_obstacle_bounds.clear()
	_crown_bounds.clear()
	_fern_bounds.clear()
	_river_obstacles.clear()
	_batch_counts.clear()
	_terrain_max_y_in_clearance = -999.0

	_build_valley_terrain()
	_build_distant_ridges()
	_build_rocks_and_cliffs()
	_build_river_water()
	_build_waterfall()
	_build_mist_plumes()
	_build_trees_and_palms()
	_build_ferns()
	_build_fireflies()
	_apply_visibility()


func _sync_atmosphere() -> void:
	var noon := absf(_hour - 12.5)
	_daylight = 1.0 - smoothstep(4.6, 7.4, noon)
	_dusk = 4.0 * _daylight * (1.0 - _daylight) * (1.0 - maxf(_cloud, _rain) * 0.75)
	_firefly_glow = 1.0 - smoothstep(0.10, 0.72, _daylight)

	var angle := (_hour - 12.5) * TAU / 24.0
	var fallback_sun := Vector3(-sin(angle), cos(angle) * 0.86 + 0.056, -0.52).normalized()
	var light_dir := _sun_direction if _sun_direction.length_squared() > 0.25 else fallback_sun

	for mat: ShaderMaterial in _materials:
		mat.set_shader_parameter(&"hour", _hour)
		mat.set_shader_parameter(&"rain", _rain)
		mat.set_shader_parameter(&"cloud", _cloud)
		mat.set_shader_parameter(&"sun_direction", _sun_direction)
		mat.set_shader_parameter(&"dim", _reduce_flashes)
		mat.set_shader_parameter(&"still", _reduced_motion)
		mat.set_shader_parameter(&"low_detail", _low_detail)
		mat.set_shader_parameter(&"daylight_u", _daylight)
		mat.set_shader_parameter(&"dusk_u", _dusk)
		mat.set_shader_parameter(&"light_dir_u", light_dir)
	_firefly_mat.set_shader_parameter(&"firefly_glow_u", _firefly_glow)
	_apply_visibility()


func _apply_visibility() -> void:
	if _undergrowth_batch:
		_undergrowth_batch.visible = not _low_detail
	if _mist_extra_batch:
		_mist_extra_batch.visible = not _low_detail
	if _fireflies_batch:
		_fireflies_batch.visible = (not _reduced_motion) and (_firefly_glow > 0.005)


func set_hour(hour: float) -> void:
	_hour = fposmod(hour, 24.0)
	_sync_atmosphere()


func set_rain(amount: float) -> void:
	_rain = clampf(amount, 0.0, 1.0)
	_sync_atmosphere()


func set_sky(sun: Vector3, cloud: float, reduce_flashes: bool) -> void:
	_sun_direction = sun.normalized() if sun.length_squared() > 0.0001 else Vector3.ZERO
	_cloud = clampf(cloud, 0.0, 1.0)
	_reduce_flashes = reduce_flashes
	_sync_atmosphere()


func set_reduced_motion(enabled: bool) -> void:
	_reduced_motion = enabled
	_sync_atmosphere()


func set_low_detail(enabled: bool) -> void:
	_low_detail = enabled
	_sync_atmosphere()


# --- Query helpers for tests and world integration ---

func clearance_aabb() -> AABB:
	return CLEARANCE_BOX


func river_level() -> float:
	return RIVER_LEVEL


func waterfall_origin() -> Vector3:
	return WATERFALL_ORIGIN


func tree_positions() -> PackedVector3Array:
	var combined := PackedVector3Array()
	combined.append_array(_canopy_positions)
	combined.append_array(_palm_positions)
	return combined


func canopy_positions() -> PackedVector3Array:
	return _canopy_positions.duplicate()


func palm_positions() -> PackedVector3Array:
	return _palm_positions.duplicate()


func rock_positions() -> PackedVector3Array:
	return _rock_positions.duplicate()


func obstacle_positions() -> PackedVector3Array:
	var combined := PackedVector3Array()
	combined.append_array(_canopy_positions)
	combined.append_array(_palm_positions)
	combined.append_array(_rock_positions)
	return combined


func obstacle_bounds() -> Array[AABB]:
	return _obstacle_bounds.duplicate()


func crown_bounds() -> Array[AABB]:
	return _crown_bounds.duplicate()


func fern_bounds() -> Array[AABB]:
	return _fern_bounds.duplicate()


func firefly_positions() -> PackedVector3Array:
	return _firefly_positions.duplicate()


func terrain_max_y_in_clearance() -> float:
	return _terrain_max_y_in_clearance


func batch_counts() -> Dictionary[String, int]:
	return _batch_counts.duplicate()


func state_snapshot() -> Dictionary:
	return {
		"hour": _hour,
		"rain": _rain,
		"cloud": _cloud,
		"sun": _sun_direction,
		"reduce_flashes": _reduce_flashes,
		"reduced_motion": _reduced_motion,
		"low_detail": _low_detail,
		"daylight": _daylight,
		"dusk": _dusk,
		"firefly_glow": _firefly_glow,
		"fireflies_visible": _fireflies_batch.visible if _fireflies_batch else ((not _reduced_motion) and (_firefly_glow > 0.005)),
		"undergrowth_visible": _undergrowth_batch.visible if _undergrowth_batch else (not _low_detail),
	}


# --- Deterministic spatial math ---

static func _box2d_dist(x: float, z: float, min_x: float, max_x: float, min_z: float, max_z: float) -> float:
	var dx := maxf(maxf(min_x - x, 0.0), x - max_x)
	var dz := maxf(maxf(min_z - z, 0.0), z - max_z)
	return sqrt(dx * dx + dz * dz)


static func _overlaps_clearance(bounds: AABB) -> bool:
	return CLEARANCE_BOX.grow(CLEARANCE_MARGIN).intersects(bounds)


static func _transformed_aabb(xf: Transform3D, local_box: AABB) -> AABB:
	var min_v := xf * local_box.get_endpoint(0)
	var max_v := min_v
	for i: int in range(1, 8):
		var pt := xf * local_box.get_endpoint(i)
		min_v = min_v.min(pt)
		max_v = max_v.max(pt)
	return AABB(min_v, max_v - min_v)


static func _river_sample(x: float, z: float) -> Vector3:
	# Returns Vector3(distance_to_centerline, interpolated_half_width, signed_side).
	var p := Vector2(x, z)
	var best_d2 := 1.0e12
	var best_hw := 7.5
	var best_side := 1.0
	for i: int in RIVER_CONTROL.size() - 1:
		var a3 := RIVER_CONTROL[i]
		var b3 := RIVER_CONTROL[i + 1]
		var a := Vector2(a3.x, a3.y)
		var b := Vector2(b3.x, b3.y)
		var ab := b - a
		var len2 := ab.length_squared()
		var t := clampf((p - a).dot(ab) / maxf(len2, 0.0001), 0.0, 1.0)
		var proj := a + ab * t
		var diff := p - proj
		var d2 := diff.length_squared()
		if d2 < best_d2:
			best_d2 = d2
			best_hw = lerpf(a3.z, b3.z, t)
			best_side = 1.0 if (ab.x * diff.y - ab.y * diff.x) >= 0.0 else -1.0
	return Vector3(sqrt(best_d2), best_hw, best_side)


func terrain_height_at(x: float, z: float) -> float:
	var river := _river_sample(x, z)
	var r_dist := river.x
	var r_hw := river.y

	# Organic valley undulation (pure deterministic trig harmonics).
	var hill_noise := (
		sin(x * 0.041 + 0.7) * cos(z * 0.037 - 0.4) * 1.65
		+ sin(x * 0.089 - z * 0.073 + 1.3) * 0.72
		+ cos(x * 0.17 + z * 0.19) * 0.24
	)

	# Gently rising valley bowl beyond the inner pavilion & river clearing.
	var radial := Vector2(x + 6.0, z * 1.15).length()
	var bowl := smoothstep(34.0, 145.0, radial) * 24.0 + smoothstep(85.0, 165.0, radial) * 14.0
	var h := -0.15 + hill_noise + bowl

	# Dramatic north basalt cliff amphitheater across the river behind the waterfall.
	var north_wall := smoothstep(-26.2, -33.5, z)
	var north_upper := smoothstep(-32.5, -48.0, z)
	var cliff_profile := 14.4 * north_wall + 7.5 * north_upper
	# Carve a stepped rock notch feeding the waterfall crest around X in [-4.5, 3.0].
	var notch := exp(-pow((x + 0.8) / 5.2, 2.0)) * smoothstep(-44.0, -30.5, z)
	cliff_profile -= notch * 1.35
	# Frame the amphitheater with taller flanking ridges on west and east of the waterfall.
	var flank := smoothstep(5.5, 24.0, absf(x + 1.0)) * smoothstep(-25.5, -36.0, z) * 5.8
	h += cliff_profile + flank

	# River canyon cut + deep waterfall plunge pool basin.
	var plunge_d := Vector2(x, z).distance_to(PLUNGE_CENTER)
	var plunge_cut := (1.0 - smoothstep(2.5, 8.8, plunge_d)) * 1.25
	var bed_depth := RIVER_LEVEL - 1.55 - plunge_cut
	var channel_t := smoothstep(r_hw - 1.4, r_hw + 5.6, r_dist)
	h = lerpf(bed_depth, h, channel_t)

	# Keep the entire pavilion clearance footprint (+1.8m border) strictly below Y = -1.0.
	var pad_d := _box2d_dist(x, z, CLEARANCE_MIN.x, CLEARANCE_MAX.x, CLEARANCE_MIN.z, CLEARANCE_MAX.z)
	if pad_d < 6.5:
		var pad_blend := smoothstep(1.8, 6.5, pad_d)
		h = lerpf(minf(h, -1.45), h, pad_blend)
	if pad_d <= 1.8:
		h = minf(h, -1.45)

	return h


# --- Valley Terrain & Distant Mountain Ridges ---

func _build_valley_terrain() -> void:
	const NX := 96
	const NZ := 96
	var xs := PackedFloat32Array()
	var zs := PackedFloat32Array()
	xs.resize(NX + 1)
	zs.resize(NZ + 1)

	# Non-linear grid spacing: ~1.1m near pavilion & waterfall, wider toward valley rim.
	for i: int in NX + 1:
		var u := (float(i) / float(NX)) * 2.0 - 1.0
		var curved := signf(u) * (absf(u) * 0.42 + pow(absf(u), 2.35) * 0.58)
		xs[i] = -6.0 + curved * 168.0
	for j: int in NZ + 1:
		var v := (float(j) / float(NZ)) * 2.0 - 1.0
		var curved := signf(v) * (absf(v) * 0.44 + pow(absf(v), 2.35) * 0.56)
		zs[j] = -14.0 + curved * 155.0

	var stride := NX + 1
	var heights := PackedFloat32Array()
	heights.resize(stride * (NZ + 1))
	for j: int in NZ + 1:
		for i: int in NX + 1:
			var x := xs[i]
			var z := zs[j]
			var y := terrain_height_at(x, z)
			heights[j * stride + i] = y
			if x >= CLEARANCE_MIN.x - 1.2 and x <= CLEARANCE_MAX.x + 1.2 and z >= CLEARANCE_MIN.z - 1.2 and z <= CLEARANCE_MAX.z + 1.2:
				_terrain_max_y_in_clearance = maxf(_terrain_max_y_in_clearance, y)

	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	# Emit each grid vertex once with precomputed normals and river/cliff vertex colors.
	for j: int in NZ + 1:
		var jl := maxi(0, j - 1)
		var jr := mini(NZ, j + 1)
		var dz := maxf(zs[jr] - zs[jl], 0.001)
		for i: int in NX + 1:
			var il := maxi(0, i - 1)
			var ir := mini(NX, i + 1)
			var dx := maxf(xs[ir] - xs[il], 0.001)
			var x := xs[i]
			var z := zs[j]
			var y := heights[j * stride + i]
			var dhdx := (heights[j * stride + ir] - heights[j * stride + il]) / dx
			var dhdz := (heights[jr * stride + i] - heights[jl * stride + i]) / dz
			var n := Vector3(-dhdx, 1.0, -dhdz).normalized()

			var river := _river_sample(x, z)
			var wet := 1.0 - smoothstep(river.y - 0.5, river.y + 3.2, river.x)
			var cliff := clampf((1.0 - n.y) * 2.1 + smoothstep(-27.0, -31.5, z) * 0.45, 0.0, 1.0)
			var moss := clampf(smoothstep(-2.1, -0.6, y) * (1.0 - cliff * 0.75), 0.0, 1.0)

			st.set_normal(n)
			st.set_uv(Vector2(x * 0.08, z * 0.08))
			st.set_color(Color(wet, moss, cliff, 0.0))
			st.add_vertex(Vector3(x, y, z))

	for j: int in NZ:
		for i: int in NX:
			var i00 := j * stride + i
			var i10 := i00 + 1
			var i01 := (j + 1) * stride + i
			var i11 := i01 + 1
			st.add_index(i00)
			st.add_index(i10)
			st.add_index(i11)
			st.add_index(i00)
			st.add_index(i11)
			st.add_index(i01)

	var mi := MeshInstance3D.new()
	mi.name = "ValleyTerrain"
	mi.mesh = st.commit()
	mi.layers = JUNGLE_LAYER
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	mi.material_override = _jungle_mat
	add_child(mi)


func _build_distant_ridges() -> void:
	# Three concentric misty rainforest mountain rings encircling the horizon.
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	var rings: Array[Dictionary] = [
		{"radius": 245.0, "base_y": -14.0, "height": 58.0, "ring_t": 0.0, "seed": 1.3},
		{"radius": 470.0, "base_y": -18.0, "height": 112.0, "ring_t": 0.5, "seed": 4.7},
		{"radius": 840.0, "base_y": -26.0, "height": 185.0, "ring_t": 1.0, "seed": 8.9},
	]
	const SEGS := 120

	for r_info: Dictionary in rings:
		var rad: float = r_info["radius"]
		var base_y: float = r_info["base_y"]
		var max_h: float = r_info["height"]
		var ring_t: float = r_info["ring_t"]
		var s: float = r_info["seed"]

		for i: int in SEGS:
			var a0 := float(i) / float(SEGS) * TAU
			var a1 := float(i + 1) / float(SEGS) * TAU
			var h0 := _ridge_profile(a0, s) * max_h
			var h1 := _ridge_profile(a1, s) * max_h

			var p00 := Vector3(cos(a0) * rad, base_y, sin(a0) * rad)
			var p10 := Vector3(cos(a1) * rad, base_y, sin(a1) * rad)
			var p01 := Vector3(cos(a0) * rad, base_y + h0, sin(a0) * rad)
			var p11 := Vector3(cos(a1) * rad, base_y + h1, sin(a1) * rad)

			var n0 := Vector3(-cos(a0), 0.32, -sin(a0)).normalized()
			var n1 := Vector3(-cos(a1), 0.32, -sin(a1)).normalized()

			# Face inward toward the valley origin.
			var verts: Array[Vector3] = [p00, p01, p11, p00, p11, p10]
			var norms: Array[Vector3] = [n0, n0, n1, n0, n1, n1]
			var elevs: Array[float] = [0.0, 1.0, 1.0, 0.0, 1.0, 0.0]
			for k: int in 6:
				st.set_normal(norms[k])
				st.set_color(Color(ring_t, elevs[k], 0.0, 1.0))
				st.add_vertex(verts[k])

	var mi := MeshInstance3D.new()
	mi.name = "RainforestRidges"
	mi.mesh = st.commit()
	mi.layers = JUNGLE_LAYER
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	mi.material_override = _jungle_mat
	add_child(mi)


static func _ridge_profile(angle: float, seed_off: float) -> float:
	# Taller dramatic peaks to the north (-Z => angle ~ -PI/2) behind the waterfall.
	var north_boost := 0.72 + 0.42 * maxf(0.0, -sin(angle))
	var waves := (
		0.48
		+ 0.24 * sin(angle * 3.0 + seed_off)
		+ 0.16 * cos(angle * 7.0 - seed_off * 1.7)
		+ 0.09 * sin(angle * 13.0 + seed_off * 2.9)
		+ 0.05 * cos(angle * 23.0 - seed_off * 0.6)
	)
	return clampf(waves * north_boost, 0.22, 1.15)


# --- Mossy Basalt Cliffs, River Boulders, and Stepping Stones ---

func _build_rocks_and_cliffs() -> void:
	var rock_frames: Array[Transform3D] = []
	var rock_traits := PackedColorArray()
	var cliff_count := 0
	var boulder_count := 0

	# 1) Stepped mossy basalt cliff buttresses framing the waterfall (Z ~ -34..-29.5).
	# Flanking buttresses reach deep below RIVER_LEVEL (-2.2m) so nothing ever hovers.
	var cliff_specs: Array[Array] = [
		# [pos, scale, yaw]
		# Main waterfall upper/middle protruding wet ledges (embedded into cliff wall)
		[Vector3(-1.0, 7.6, -31.2), Vector3(4.8, 1.45, 2.4), 0.05],
		[Vector3(-3.8, 3.2, -30.2), Vector3(3.3, 1.35, 2.2), -0.18],
		[Vector3(2.4, 3.0, -30.0), Vector3(3.1, 1.30, 2.1), 0.22],
		[Vector3(-0.8, 13.2, -32.8), Vector3(5.8, 1.7, 2.8), 0.02],
		# Flanking basalt columns & dark wet cliff walls rooted below riverbed
		[Vector3(-7.6, 3.4, -31.2), Vector3(3.8, 9.6, 3.8), 0.24],
		[Vector3(-11.4, 4.4, -32.2), Vector3(4.6, 11.4, 4.4), -0.31],
		[Vector3(-16.2, 4.0, -31.4), Vector3(5.2, 10.6, 4.6), 0.48],
		[Vector3(6.2, 3.2, -31.0), Vector3(3.6, 9.4, 3.6), -0.22],
		[Vector3(10.0, 4.2, -32.0), Vector3(4.5, 11.2, 4.2), 0.35],
		[Vector3(14.8, 3.8, -31.2), Vector3(5.0, 10.4, 4.4), -0.44],
		# Lower wet rocks seated firmly in the plunge pool & shoreline
		[Vector3(-6.4, -1.3, -28.8), Vector3(2.6, 2.4, 2.4), 0.42],
		[Vector3(5.2, -1.4, -28.7), Vector3(2.5, 2.3, 2.3), -0.37],
	]
	for spec: Array in cliff_specs:
		var pos: Vector3 = spec[0]
		var sc: Vector3 = spec[1]
		var yaw: float = spec[2]
		if _try_add_rock(pos, sc, yaw, 0.0, rock_frames, rock_traits, true):
			cliff_count += 1

	# Additional grounded basalt outcrops along the cliff rim plateau & shoreline talus.
	for i: int in 42:
		var x := _rng.randf_range(-28.0, 22.0)
		if x > -5.5 and x < 4.5:
			# Keep the direct waterfall cascade face cleanly exposed.
			x = -6.8 - _rng.randf_range(0.0, 15.0) if (i % 2 == 0) else 5.4 + _rng.randf_range(0.0, 15.0)
		var is_talus := i < 20
		var z := _rng.randf_range(-30.6, -27.8) if is_talus else _rng.randf_range(-40.0, -34.2)
		var base_y := terrain_height_at(x, z)
		var sc := Vector3(_rng.randf_range(1.6, 3.6), _rng.randf_range(1.5, 3.4), _rng.randf_range(1.6, 3.4))
		var y := RIVER_LEVEL + sc.y * 0.18 if is_talus else base_y - sc.y * 0.42
		var pos := Vector3(x, y, z)
		if _try_add_rock(pos, sc, _rng.randf_range(0.0, TAU), _rng.randf_range(-0.15, 0.15), rock_frames, rock_traits, is_talus):
			cliff_count += 1

	# 2) Mossy river boulders along banks & partially submerged in the current.
	for i: int in 96:
		var seg := _rng.randi_range(2, RIVER_CONTROL.size() - 4)
		var a3 := RIVER_CONTROL[seg]
		var b3 := RIVER_CONTROL[seg + 1]
		var t := _rng.randf()
		var center := Vector2(lerpf(a3.x, b3.x, t), lerpf(a3.y, b3.y, t))
		var hw := lerpf(a3.z, b3.z, t)
		var tangent := Vector2(b3.x - a3.x, b3.y - a3.y).normalized()
		var perp := Vector2(-tangent.y, tangent.x)
		var side := -1.0 if _rng.randf() < 0.5 else 1.0
		# Cluster boulders mostly along shorelines, with ~22% mid-stream for whitewater wakes.
		var offset_frac := _rng.randf_range(0.15, 0.65) if _rng.randf() < 0.22 else _rng.randf_range(0.74, 1.24)
		var xz := center + perp * (side * hw * offset_frac)
		var ground_y := terrain_height_at(xz.x, xz.y)
		if ground_y > 1.6:
			# Skip steep vertical north cliff faces so river boulders stay grounded on banks/water.
			continue
		var sc := Vector3(_rng.randf_range(0.55, 1.85), _rng.randf_range(0.42, 1.25), _rng.randf_range(0.55, 1.75))
		var y := maxf(ground_y - sc.y * 0.12, RIVER_LEVEL - sc.y * 0.32)
		var pos := Vector3(xz.x, y, xz.y)
		if _try_add_rock(pos, sc, _rng.randf_range(0.0, TAU), _rng.randf_range(-0.22, 0.22), rock_frames, rock_traits, true):
			boulder_count += 1

	var rock_mesh := _build_rock_mesh()
	_create_multimesh("RocksAndCliffs", rock_mesh, rock_frames, rock_traits, _jungle_mat)
	_batch_counts["cliffs"] = cliff_count
	_batch_counts["rocks"] = boulder_count

	# 3) Flat mossy stepping stones across shallow riverbars (strictly outside clearance box).
	var step_frames: Array[Transform3D] = []
	var step_traits := PackedColorArray()
	var step_coords: Array[Vector2] = [
		# West-north shallow ford
		Vector2(-21.2, -13.0), Vector2(-19.5, -13.9), Vector2(-17.8, -14.7),
		Vector2(-16.0, -15.6), Vector2(-14.3, -16.7), Vector2(-12.8, -18.0),
		Vector2(-11.6, -19.5),
		# East-north shallow ford
		Vector2(10.8, -13.1), Vector2(12.4, -14.0), Vector2(14.0, -15.1),
		Vector2(15.6, -16.4), Vector2(17.1, -17.9), Vector2(18.5, -19.4),
		Vector2(19.9, -20.8),
	]
	for p2: Vector2 in step_coords:
		var sc := Vector3(_rng.randf_range(0.75, 1.05), _rng.randf_range(0.32, 0.46), _rng.randf_range(0.68, 0.96))
		var pos := Vector3(p2.x, RIVER_LEVEL + 0.08, p2.y)
		var basis := Basis(Vector3.UP, _rng.randf_range(0.0, TAU)).scaled_local(sc)
		var xf := Transform3D(basis, pos)
		var bounds := _transformed_aabb(xf, STEP_STONE_LOCAL_AABB)
		if _overlaps_clearance(bounds):
			continue
		step_frames.append(xf)
		step_traits.append(Color(KIND_ROCK, _rng.randf(), 0.0, 0.0))
		_rock_positions.append(pos)
		_obstacle_bounds.append(bounds)
		_river_obstacles.append(Vector4(pos.x, pos.z, maxf(sc.x, sc.z) * 1.15, 0.72))

	var stone_mesh := _build_stepping_stone_mesh()
	_create_multimesh("SteppingStones", stone_mesh, step_frames, step_traits, _jungle_mat)
	_batch_counts["stepping_stones"] = step_frames.size()


func _try_add_rock(pos: Vector3, sc: Vector3, yaw: float, tilt: float, frames: Array[Transform3D], traits: PackedColorArray, add_foam: bool) -> bool:
	var basis := (Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT, tilt)).scaled_local(sc)
	var xf := Transform3D(basis, pos)
	var bounds := _transformed_aabb(xf, ROCK_LOCAL_AABB)
	if _overlaps_clearance(bounds):
		return false
	frames.append(xf)
	traits.append(Color(KIND_ROCK, _rng.randf(), 0.0, 0.0))
	_rock_positions.append(pos)
	_obstacle_bounds.append(bounds)
	if add_foam and pos.y < RIVER_LEVEL + 2.2:
		var r := maxf(sc.x, sc.z) * 1.1
		_river_obstacles.append(Vector4(pos.x, pos.z, r, 1.0))
	return true


# --- River Water Surface Ribbon ---

func _build_river_water() -> void:
	# Smooth Catmull-Rom-like dense stations along RIVER_CONTROL.
	var stations: Array[Vector3] = []
	const SUB := 6
	for i: int in RIVER_CONTROL.size() - 1:
		var p0 := RIVER_CONTROL[maxi(0, i - 1)]
		var p1 := RIVER_CONTROL[i]
		var p2 := RIVER_CONTROL[i + 1]
		var p3 := RIVER_CONTROL[mini(RIVER_CONTROL.size() - 1, i + 2)]
		var steps := SUB if i < RIVER_CONTROL.size() - 2 else SUB + 1
		for s: int in steps:
			var t := float(s) / float(SUB)
			var pt := _catmull_rom_vec3(p0, p1, p2, p3, t)
			stations.append(pt)

	const ACROSS := 14
	var rows: Array[Array] = []
	var arc_len := 0.0
	var prev_center := Vector2(stations[0].x, stations[0].y)

	for idx: int in stations.size():
		var st_pt := stations[idx]
		var c := Vector2(st_pt.x, st_pt.y)
		if idx > 0:
			arc_len += c.distance_to(prev_center)
		prev_center = c
		var c_prev := Vector2(stations[maxi(0, idx - 1)].x, stations[maxi(0, idx - 1)].y)
		var c_next := Vector2(stations[mini(stations.size() - 1, idx + 1)].x, stations[mini(stations.size() - 1, idx + 1)].y)
		var tangent := (c_next - c_prev).normalized()
		var perp := Vector2(-tangent.y, tangent.x)
		# Tuck 1.35m under each mossy bank so there are zero shoreline cracks.
		var hw := st_pt.z + 1.35

		var row: Array[Dictionary] = []
		for j: int in ACROSS + 1:
			var u := float(j) / float(ACROSS)
			var lat := (u * 2.0 - 1.0) * hw
			var xz := c + perp * lat
			var plunge := 1.0 - smoothstep(1.8, 8.2, xz.distance_to(PLUNGE_CENTER))
			var shallow := smoothstep(0.60, 0.98, absf(u * 2.0 - 1.0))
			var boulder_foam := 0.0
			for obs: Vector4 in _river_obstacles:
				var d := xz.distance_to(Vector2(obs.x, obs.y))
				if d < obs.z + 1.65:
					boulder_foam = maxf(boulder_foam, (1.0 - smoothstep(obs.z * 0.45, obs.z + 1.65, d)) * obs.w)
			row.append({
				"pos": Vector3(xz.x, RIVER_LEVEL, xz.y),
				"uv": Vector2(u, arc_len),
				"color": Color(plunge, boulder_foam, shallow, 1.0),
			})
		rows.append(row)

	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i: int in rows.size() - 1:
		for j: int in ACROSS:
			var v00: Dictionary = rows[i][j]
			var v10: Dictionary = rows[i + 1][j]
			var v11: Dictionary = rows[i + 1][j + 1]
			var v01: Dictionary = rows[i][j + 1]
			for v: Dictionary in [v00, v10, v11, v00, v11, v01]:
				var uv_v: Vector2 = v["uv"]
				var col_v: Color = v["color"]
				var pos_v: Vector3 = v["pos"]
				st.set_normal(Vector3.UP)
				st.set_uv(uv_v)
				st.set_color(col_v)
				st.add_vertex(pos_v)

	var mi := MeshInstance3D.new()
	mi.name = "RiverWater"
	mi.mesh = st.commit()
	mi.layers = JUNGLE_LAYER
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	mi.material_override = _water_mat
	add_child(mi)


static func _catmull_rom_vec3(p0: Vector3, p1: Vector3, p2: Vector3, p3: Vector3, t: float) -> Vector3:
	var t2 := t * t
	var t3 := t2 * t
	return 0.5 * (
		(2.0 * p1)
		+ (-p0 + p2) * t
		+ (2.0 * p0 - 5.0 * p1 + 4.0 * p2 - p3) * t2
		+ (-p0 + 3.0 * p1 - 3.0 * p2 + p3) * t3
	)


# --- Multi-Tiered Tropical Waterfall & Mist Plume ---

func _build_waterfall() -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	# Upper tier cascades (Y = 13.8 -> 8.1)
	_add_cascade_ribbon(st, -3.5, 1.4, 13.8, 8.1, -31.8, -30.4, 0.72, 0.35, 0.85)
	_add_cascade_ribbon(st, 1.8, 3.4, 13.4, 8.1, -31.5, -30.3, 0.55, 0.45, 0.75)

	# Middle split tier spilling off the mossy basalt shelf (Y = 8.2 -> 3.4)
	_add_cascade_ribbon(st, -5.3, -2.3, 8.2, 3.4, -30.5, -29.2, 0.65, 0.65, 0.95)
	_add_cascade_ribbon(st, -2.1, 1.6, 8.3, 3.4, -30.4, -29.0, 0.78, 0.70, 1.00)
	_add_cascade_ribbon(st, 1.8, 3.8, 8.1, 3.4, -30.3, -29.1, 0.60, 0.62, 0.90)

	# Lower broad whitewater curtain plunging into the basin (Y = 3.5 -> -2.4)
	_add_cascade_ribbon(st, -5.7, 4.1, 3.5, -2.45, -29.2, -27.7, 0.95, 0.95, 1.00)
	# Layered inner spray veil slightly forward for rich depth.
	_add_cascade_ribbon(st, -4.4, 3.0, 3.2, -2.40, -28.8, -27.3, 0.85, 1.00, 0.88)

	# Frothy plunge pool boil apron sitting just above RIVER_LEVEL.
	const BOIL_SEGS := 14
	for i: int in BOIL_SEGS:
		var u0 := float(i) / float(BOIL_SEGS)
		var u1 := float(i + 1) / float(BOIL_SEGS)
		var x0 := lerpf(-6.4, 4.8, u0)
		var x1 := lerpf(-6.4, 4.8, u1)
		var arch0 := sin(u0 * PI) * 1.1
		var arch1 := sin(u1 * PI) * 1.1
		var p00 := Vector3(x0, RIVER_LEVEL + 0.08, -28.2)
		var p10 := Vector3(x1, RIVER_LEVEL + 0.08, -28.2)
		var p01 := Vector3(x0, RIVER_LEVEL + 0.05, -25.4 + arch0)
		var p11 := Vector3(x1, RIVER_LEVEL + 0.05, -25.4 + arch1)
		var c := Color(1.0, 1.0, 1.0, 1.0)
		var quad_pos: Array[Vector3] = [p00, p10, p11, p00, p11, p01]
		var quad_uv: Array[Vector2] = [
			Vector2(u0, 0.0), Vector2(u1, 0.0), Vector2(u1, 1.0),
			Vector2(u0, 0.0), Vector2(u1, 1.0), Vector2(u0, 1.0),
		]
		for k: int in 6:
			st.set_normal(Vector3.UP)
			st.set_uv(quad_uv[k])
			st.set_color(c)
			st.add_vertex(quad_pos[k])

	var mi := MeshInstance3D.new()
	mi.name = "WaterfallCascades"
	mi.mesh = st.commit()
	mi.layers = JUNGLE_LAYER
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	mi.material_override = _waterfall_mat
	add_child(mi)


func _add_cascade_ribbon(
	st: SurfaceTool,
	x_min: float,
	x_max: float,
	y_top: float,
	y_bot: float,
	z_top: float,
	z_bot: float,
	arc_bulge: float,
	speed_weight: float,
	ledge_boost: float
) -> void:
	const NU := 10
	const NV := 10
	var grid: Array[Array] = []
	for j: int in NV + 1:
		var v := float(j) / float(NV)
		var row: Array[Vector3] = []
		for i: int in NU + 1:
			var u := float(i) / float(NU)
			var x := lerpf(x_min, x_max, u)
			# Parabolic gravity arc bowing outward toward +Z (facing the pavilion).
			var y := lerpf(y_top, y_bot, pow(v, 1.18))
			var z := lerpf(z_top, z_bot, sqrt(v)) + sin(v * PI) * arc_bulge * (0.65 + 0.35 * sin(u * PI))
			z += sin(u * PI * 3.0 + y_top) * 0.14
			row.append(Vector3(x, y, z))
		grid.append(row)

	var col := Color(speed_weight, ledge_boost, 0.0, 1.0)
	for j: int in NV:
		for i: int in NU:
			var p00: Vector3 = grid[j][i]
			var p10: Vector3 = grid[j][i + 1]
			var p11: Vector3 = grid[j + 1][i + 1]
			var p01: Vector3 = grid[j + 1][i]
			var u0 := float(i) / float(NU)
			var u1 := float(i + 1) / float(NU)
			var v0 := float(j) / float(NV)
			var v1 := float(j + 1) / float(NV)
			var n := (p10 - p00).cross(p01 - p00).normalized()
			if n.z < 0.0:
				n = -n
			var tri_pos: Array[Vector3] = [p00, p10, p11, p00, p11, p01]
			var tri_uv: Array[Vector2] = [
				Vector2(u0, v0), Vector2(u1, v0), Vector2(u1, v1),
				Vector2(u0, v0), Vector2(u1, v1), Vector2(u0, v1),
			]
			for k: int in 6:
				st.set_normal(n)
				st.set_uv(tri_uv[k])
				st.set_color(col)
				st.add_vertex(tri_pos[k])


func _build_mist_plumes() -> void:
	var primary_frames: Array[Transform3D] = []
	var primary_traits := PackedColorArray()
	var extra_frames: Array[Transform3D] = []
	var extra_traits := PackedColorArray()

	# Plunge pool mist cloud & ledge spray plumes.
	for i: int in 28:
		var is_ledge := i >= 20
		var x := _rng.randf_range(-5.8, 4.2) if not is_ledge else _rng.randf_range(-4.5, 3.2)
		var z := _rng.randf_range(-28.4, -21.8) if not is_ledge else _rng.randf_range(-30.2, -28.0)
		var y := _rng.randf_range(-1.3, 3.2) if not is_ledge else _rng.randf_range(3.0, 9.2)
		var w := _rng.randf_range(4.2, 7.6) if not is_ledge else _rng.randf_range(3.2, 5.4)
		var h := _rng.randf_range(3.2, 5.6) if not is_ledge else _rng.randf_range(2.6, 4.4)
		var yaw := _rng.randf_range(-0.65, 0.65)
		var frame := Transform3D(Basis(Vector3.UP, yaw).scaled_local(Vector3(w, h, 1.0)), Vector3(x, y, z))
		var custom := Color(_rng.randf(), _rng.randf(), _rng.randf_range(0.65, 1.1), 0.0)
		if i < 16:
			primary_frames.append(frame)
			primary_traits.append(custom)
		else:
			extra_frames.append(frame)
			extra_traits.append(custom)

	var quad := QuadMesh.new()
	quad.size = Vector2(1.0, 1.0)
	var mist_bounds := AABB(Vector3(-12.0, -3.0, -33.0), Vector3(24.0, 16.0, 16.0))
	_create_multimesh("WaterfallMist", quad, primary_frames, primary_traits, _mist_mat, mist_bounds)
	_mist_extra_batch = _create_multimesh("WaterfallMistExtra", quad, extra_frames, extra_traits, _mist_mat, mist_bounds)
	_batch_counts["mist"] = primary_frames.size() + extra_frames.size()


# --- Lush Broadleaf Canopy Trees & Tall Curving Tropical Palms ---

func _build_trees_and_palms() -> void:
	var canopy_trunk_frames: Array[Transform3D] = []
	var canopy_trunk_traits := PackedColorArray()
	var canopy_crown_frames: Array[Transform3D] = []
	var canopy_crown_traits := PackedColorArray()

	var palm_trunk_frames: Array[Transform3D] = []
	var palm_trunk_traits := PackedColorArray()
	var palm_crown_frames: Array[Transform3D] = []
	var palm_crown_traits := PackedColorArray()

	# 1) Broadleaf tropical rainforest trees framing the valley, cliff rim, and banks.
	var tree_attempts := 0
	while _canopy_positions.size() < 156 and tree_attempts < 950:
		tree_attempts += 1
		var x: float
		var z: float
		if tree_attempts <= 340:
			# Inner scenic ring: north cliff top, west/east canyon banks, south garden rim.
			x = _rng.randf_range(-62.0, 62.0)
			z = _rng.randf_range(-58.0, 44.0)
		else:
			# Outer rainforest valley slopes.
			var ang := _rng.randf_range(0.0, TAU)
			var rad := _rng.randf_range(44.0, 128.0)
			x = -6.0 + cos(ang) * rad
			z = -12.0 + sin(ang) * rad

		# Keep direct waterfall face & plunge sightline open from the pavilion.
		if x > -8.5 and x < 6.8 and z > -33.2 and z < -8.0:
			continue

		# Stay outside the pavilion clearance zone with generous horizontal margin for trunks & boughs.
		var pad_d := _box2d_dist(x, z, CLEARANCE_MIN.x, CLEARANCE_MAX.x, CLEARANCE_MIN.z, CLEARANCE_MAX.z)
		if pad_d < 3.6:
			continue

		# Stay out of the river water channel.
		var river := _river_sample(x, z)
		if river.x < river.y + 1.8:
			continue

		var ground_y := terrain_height_at(x, z)
		if ground_y < RIVER_LEVEL + 0.45:
			continue
		# Avoid rooting trunks on sheer vertical cliff faces.
		var slope := absf(terrain_height_at(x + 1.2, z) - terrain_height_at(x - 1.2, z)) + absf(terrain_height_at(x, z + 1.2) - terrain_height_at(x, z - 1.2))
		if slope > 2.4:
			continue

		var height := _rng.randf_range(8.0, 16.5)
		var trunk_r := _rng.randf_range(0.36, 0.68)
		var crown_r := _rng.randf_range(3.2, 6.2)

		# Maintain pleasing spacing between nearby trunks.
		var too_close := false
		for prev: Vector3 in _canopy_positions:
			if Vector2(prev.x - x, prev.z - z).length_squared() < 14.5:
				too_close = true
				break
		if too_close:
			continue

		var yaw := _rng.randf_range(0.0, TAU)
		var lean_x := _rng.randf_range(-0.07, 0.07)
		var lean_z := _rng.randf_range(-0.07, 0.07)
		var trunk_basis := (Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT, lean_x) * Basis(Vector3.FORWARD, lean_z)).scaled_local(Vector3(trunk_r, height, trunk_r))
		var base_pos := Vector3(x, ground_y - 0.65, z)
		var trunk_xf := Transform3D(trunk_basis, base_pos)

		var crown_pos := base_pos + trunk_basis.y * 0.94
		var crown_basis := Basis(Vector3.UP, yaw + _rng.randf_range(-0.5, 0.5)).scaled_local(Vector3(crown_r, crown_r * _rng.randf_range(0.55, 0.80), crown_r))
		var crown_xf := Transform3D(crown_basis, crown_pos)

		var trunk_bounds := _transformed_aabb(trunk_xf, CANOPY_TRUNK_LOCAL_AABB)
		var crown_bounds := _transformed_aabb(crown_xf, CANOPY_CROWN_LOCAL_AABB)
		if _overlaps_clearance(trunk_bounds) or _overlaps_clearance(crown_bounds):
			continue

		var seed_val := _rng.randf()
		canopy_trunk_frames.append(trunk_xf)
		canopy_trunk_traits.append(Color(KIND_TRUNK, seed_val, 0.0, 0.0))
		canopy_crown_frames.append(crown_xf)
		canopy_crown_traits.append(Color(KIND_CANOPY, seed_val, 0.0, 0.0))

		_canopy_positions.append(base_pos)
		_obstacle_bounds.append(trunk_bounds)
		_obstacle_bounds.append(crown_bounds)
		_crown_bounds.append(crown_bounds)

	# 2) Tall curving tropical palms leaning gracefully over riverbanks and cliff shoulders.
	var palm_attempts := 0
	while _palm_positions.size() < 64 and palm_attempts < 600:
		palm_attempts += 1
		var x: float
		var z: float
		if palm_attempts <= 280:
			# Favor scenic riverbank & waterfall-flank locations.
			var seg := _rng.randi_range(2, RIVER_CONTROL.size() - 4)
			var a3 := RIVER_CONTROL[seg]
			var b3 := RIVER_CONTROL[seg + 1]
			var t := _rng.randf()
			var c := Vector2(lerpf(a3.x, b3.x, t), lerpf(a3.y, b3.y, t))
			var hw := lerpf(a3.z, b3.z, t)
			var tan_v := Vector2(b3.x - a3.x, b3.y - a3.y).normalized()
			var perp := Vector2(-tan_v.y, tan_v.x)
			var side := -1.0 if _rng.randf() < 0.5 else 1.0
			var xz := c + perp * (side * (hw + _rng.randf_range(1.6, 8.5)))
			x = xz.x
			z = xz.y
		else:
			x = _rng.randf_range(-58.0, 58.0)
			z = _rng.randf_range(-46.0, 34.0)

		# Keep direct waterfall curtain unobstructed.
		if x > -6.5 and x < 5.0 and z > -31.5 and z < -9.5:
			continue

		var pad_d := _box2d_dist(x, z, CLEARANCE_MIN.x, CLEARANCE_MAX.x, CLEARANCE_MIN.z, CLEARANCE_MAX.z)
		if pad_d < 3.0:
			continue

		var river := _river_sample(x, z)
		if river.x < river.y + 1.1:
			continue

		var ground_y := terrain_height_at(x, z)
		if ground_y < RIVER_LEVEL + 0.3:
			continue
		var slope := absf(terrain_height_at(x + 1.0, z) - terrain_height_at(x - 1.0, z)) + absf(terrain_height_at(x, z + 1.0) - terrain_height_at(x, z - 1.0))
		if slope > 2.2:
			continue

		var height := _rng.randf_range(7.2, 13.5)
		var trunk_r := _rng.randf_range(0.20, 0.30)
		var yaw := _rng.randf_range(0.0, TAU)
		var base_pos := Vector3(x, ground_y - 0.60, z)
		var trunk_basis := Basis(Vector3.UP, yaw).scaled_local(Vector3(trunk_r, height, trunk_r))
		var trunk_xf := Transform3D(trunk_basis, base_pos)
		var apex_pos := base_pos + trunk_basis * Vector3(0.0, 1.0, 8.0)

		var frond_scale := _rng.randf_range(2.6, 3.8)
		var crown_basis := Basis(Vector3.UP, yaw + _rng.randf_range(-0.4, 0.4)).scaled_local(Vector3(frond_scale, frond_scale * 0.85, frond_scale))
		var crown_xf := Transform3D(crown_basis, apex_pos)

		var trunk_bounds := _transformed_aabb(trunk_xf, PALM_TRUNK_LOCAL_AABB)
		var crown_bounds := _transformed_aabb(crown_xf, PALM_CROWN_LOCAL_AABB)
		if _overlaps_clearance(trunk_bounds) or _overlaps_clearance(crown_bounds):
			continue

		var too_close := false
		for prev: Vector3 in _palm_positions:
			if Vector2(prev.x - x, prev.z - z).length_squared() < 9.0:
				too_close = true
				break
		if too_close:
			continue

		var seed_val := _rng.randf()
		palm_trunk_frames.append(trunk_xf)
		palm_trunk_traits.append(Color(KIND_TRUNK, seed_val, 0.0, 0.0))
		palm_crown_frames.append(crown_xf)
		palm_crown_traits.append(Color(KIND_PALM_FROND, seed_val, 0.0, 0.0))

		_palm_positions.append(base_pos)
		_obstacle_bounds.append(trunk_bounds)
		_obstacle_bounds.append(crown_bounds)
		_crown_bounds.append(crown_bounds)

	_create_multimesh("CanopyTrunks", _build_canopy_trunk_mesh(), canopy_trunk_frames, canopy_trunk_traits, _jungle_mat)
	_create_multimesh("CanopyCrowns", _build_canopy_crown_mesh(), canopy_crown_frames, canopy_crown_traits, _jungle_mat)
	_create_multimesh("PalmTrunks", _build_palm_trunk_mesh(), palm_trunk_frames, palm_trunk_traits, _jungle_mat)
	_create_multimesh("PalmCrowns", _build_palm_frond_crown_mesh(), palm_crown_frames, palm_crown_traits, _jungle_mat)
	_batch_counts["trees"] = canopy_trunk_frames.size()
	_batch_counts["palms"] = palm_trunk_frames.size()


# --- Riverbank Ferns & Tropical Undergrowth ---

func _build_ferns() -> void:
	var primary_frames: Array[Transform3D] = []
	var primary_traits := PackedColorArray()
	var extra_frames: Array[Transform3D] = []
	var extra_traits := PackedColorArray()

	var attempts := 0
	var total := 0
	while total < 248 and attempts < 1100:
		attempts += 1
		var x: float
		var z: float
		if attempts <= 700:
			# Lush riverbank & waterfall-ledge ferns.
			var seg := _rng.randi_range(2, RIVER_CONTROL.size() - 4)
			var a3 := RIVER_CONTROL[seg]
			var b3 := RIVER_CONTROL[seg + 1]
			var t := _rng.randf()
			var c := Vector2(lerpf(a3.x, b3.x, t), lerpf(a3.y, b3.y, t))
			var hw := lerpf(a3.z, b3.z, t)
			var tan_v := Vector2(b3.x - a3.x, b3.y - a3.y).normalized()
			var perp := Vector2(-tan_v.y, tan_v.x)
			var side := -1.0 if _rng.randf() < 0.5 else 1.0
			var xz := c + perp * (side * (hw + _rng.randf_range(0.5, 5.8)))
			x = xz.x
			z = xz.y
		else:
			x = _rng.randf_range(-44.0, 46.0)
			z = _rng.randf_range(-38.0, 26.0)

		var river := _river_sample(x, z)
		if river.x < river.y + 0.35:
			continue

		var ground_y := terrain_height_at(x, z)
		if ground_y < RIVER_LEVEL + 0.08:
			continue
		var slope := absf(terrain_height_at(x + 0.8, z) - terrain_height_at(x - 0.8, z)) + absf(terrain_height_at(x, z + 0.8) - terrain_height_at(x, z - 0.8))
		if slope > 1.8:
			continue

		var sc := _rng.randf_range(0.85, 2.05)
		var pos := Vector3(x, ground_y - 0.06, z)
		var yaw := _rng.randf_range(0.0, TAU)
		var tilt := _rng.randf_range(-0.12, 0.12)
		var frame := Transform3D((Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT, tilt)).scaled_local(Vector3(sc, sc * _rng.randf_range(0.75, 1.15), sc)), pos)
		var bounds := _transformed_aabb(frame, FERN_LOCAL_AABB)
		if _overlaps_clearance(bounds):
			continue
		var custom := Color(KIND_FERN, _rng.randf(), 0.0, 0.0)
		if total < 136:
			primary_frames.append(frame)
			primary_traits.append(custom)
		else:
			extra_frames.append(frame)
			extra_traits.append(custom)
		_obstacle_bounds.append(bounds)
		_fern_bounds.append(bounds)
		total += 1

	var fern_mesh := _build_fern_mesh()
	_create_multimesh("RiverbankFerns", fern_mesh, primary_frames, primary_traits, _jungle_mat)
	_undergrowth_batch = _create_multimesh("JungleUndergrowth", fern_mesh, extra_frames, extra_traits, _jungle_mat)
	_batch_counts["ferns"] = primary_frames.size()
	_batch_counts["undergrowth"] = extra_frames.size()


# --- Bioluminescent Night Fireflies ---

func _build_fireflies() -> void:
	var frames: Array[Transform3D] = []
	var traits := PackedColorArray()

	var attempts := 0
	while _firefly_positions.size() < 136 and attempts < 600:
		attempts += 1
		var seg := _rng.randi_range(3, RIVER_CONTROL.size() - 4)
		var a3 := RIVER_CONTROL[seg]
		var b3 := RIVER_CONTROL[seg + 1]
		var t := _rng.randf()
		var c := Vector2(lerpf(a3.x, b3.x, t), lerpf(a3.y, b3.y, t))
		var hw := lerpf(a3.z, b3.z, t)
		var tan_v := Vector2(b3.x - a3.x, b3.y - a3.y).normalized()
		var perp := Vector2(-tan_v.y, tan_v.x)
		var side := -1.0 if _rng.randf() < 0.5 else 1.0
		var xz := c + perp * (side * _rng.randf_range(hw * 0.45, hw + 7.5))

		var pad_d := _box2d_dist(xz.x, xz.y, CLEARANCE_MIN.x, CLEARANCE_MAX.x, CLEARANCE_MIN.z, CLEARANCE_MAX.z)
		if pad_d < 1.65:
			continue

		var base_y := maxf(terrain_height_at(xz.x, xz.y), RIVER_LEVEL)
		var y := base_y + _rng.randf_range(0.45, 3.8)
		var pos := Vector3(xz.x, y, xz.y)
		# Guard full firefly drift radius (1.30m) + billboard radius (0.17m) outside clearance.
		if _overlaps_clearance(AABB(pos - Vector3.ONE * 1.5, Vector3.ONE * 3.0)):
			continue

		var size := _rng.randf_range(0.14, 0.28)
		frames.append(Transform3D(Basis.IDENTITY.scaled(Vector3.ONE * size), pos))
		traits.append(Color(_rng.randf(), _rng.randf(), _rng.randf(), _rng.randf()))
		_firefly_positions.append(pos)

	var quad := QuadMesh.new()
	quad.size = Vector2(1.0, 1.0)
	var fly_bounds := AABB(Vector3(-80.0, -4.0, -55.0), Vector3(150.0, 26.0, 110.0))
	_fireflies_batch = _create_multimesh("NightFireflies", quad, frames, traits, _firefly_mat, fly_bounds)
	_batch_counts["fireflies"] = frames.size()


# --- MultiMesh Helper ---

func _create_multimesh(
	label: String,
	shape: Mesh,
	frames: Array[Transform3D],
	traits: PackedColorArray,
	mat: Material,
	bounds := AABB()
) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.mesh = shape
	mm.instance_count = frames.size()
	for i: int in frames.size():
		mm.set_instance_transform(i, frames[i])
		mm.set_instance_custom_data(i, traits[i])

	var inst := MultiMeshInstance3D.new()
	inst.name = label
	inst.layers = JUNGLE_LAYER
	inst.multimesh = mm
	if bounds.has_volume():
		inst.custom_aabb = bounds
	inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	inst.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	inst.material_override = mat
	add_child(inst)
	return inst


# --- Procedural Silhouette Mesh Generators ---

func _build_canopy_trunk_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	const SEGS := 7
	const RINGS := 6
	for r: int in RINGS:
		var t0 := float(r) / float(RINGS)
		var t1 := float(r + 1) / float(RINGS)
		# Flared buttress root base tapering smoothly toward upper trunk.
		var rad0 := lerpf(1.45, 0.42, pow(t0, 0.65))
		var rad1 := lerpf(1.45, 0.42, pow(t1, 0.65))
		var ox0 := sin(t0 * PI) * 0.12
		var ox1 := sin(t1 * PI) * 0.12
		for s: int in SEGS:
			var u0 := float(s) / float(SEGS)
			var u1 := float(s + 1) / float(SEGS)
			var a0 := u0 * TAU
			var a1 := u1 * TAU
			# Buttress rib fluting near base.
			var f0 := 1.0 + (1.0 - t0) * 0.25 * cos(a0 * 3.0)
			var f1 := 1.0 + (1.0 - t0) * 0.25 * cos(a1 * 3.0)
			var g0 := 1.0 + (1.0 - t1) * 0.25 * cos(a0 * 3.0)
			var g1 := 1.0 + (1.0 - t1) * 0.25 * cos(a1 * 3.0)
			var p00 := Vector3(ox0 + cos(a0) * rad0 * f0, t0, sin(a0) * rad0 * f0)
			var p10 := Vector3(ox0 + cos(a1) * rad0 * f1, t0, sin(a1) * rad0 * f1)
			var p11 := Vector3(ox1 + cos(a1) * rad1 * g1, t1, sin(a1) * rad1 * g1)
			var p01 := Vector3(ox1 + cos(a0) * rad1 * g0, t1, sin(a0) * rad1 * g0)
			var n0 := Vector3(cos(a0), 0.15, sin(a0)).normalized()
			var n1 := Vector3(cos(a1), 0.15, sin(a1)).normalized()
			_emit_quad_uv(st, p00, p10, p11, p01, n0, n1, n1, n0, Vector2(u0, t0), Vector2(u1, t0), Vector2(u1, t1), Vector2(u0, t1))

	return st.commit()


func _build_canopy_crown_mesh() -> ArrayMesh:
	# Multi-lobed rainforest umbrella canopy (7 overlapping organic bough domes).
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	var lobes: Array[Vector4] = [
		Vector4(0.0, 0.18, 0.0, 0.66),
		Vector4(0.52, 0.02, 0.18, 0.48),
		Vector4(-0.48, 0.04, 0.26, 0.50),
		Vector4(0.16, 0.00, -0.52, 0.48),
		Vector4(-0.34, -0.04, -0.40, 0.44),
		Vector4(0.42, -0.05, -0.32, 0.42),
		Vector4(-0.12, 0.34, -0.08, 0.42),
	]
	for lobe_idx: int in lobes.size():
		var lb := lobes[lobe_idx]
		var center := Vector3(lb.x, lb.y, lb.z)
		var rad := lb.w
		_add_organic_dome(st, center, Vector3(rad, rad * 0.62, rad), 7, 4, float(lobe_idx) * 2.13)

	return st.commit()


func _add_organic_dome(st: SurfaceTool, center: Vector3, scale_v: Vector3, segs: int, rings: int, phase: float) -> void:
	for r: int in rings:
		var v0 := float(r) / float(rings) * PI - PI * 0.5
		var v1 := float(r + 1) / float(rings) * PI - PI * 0.5
		for s: int in segs:
			var a0 := float(s) / float(segs) * TAU
			var a1 := float(s + 1) / float(segs) * TAU
			var p00 := _dome_pt(center, scale_v, a0, v0, phase)
			var p10 := _dome_pt(center, scale_v, a1, v0, phase)
			var p11 := _dome_pt(center, scale_v, a1, v1, phase)
			var p01 := _dome_pt(center, scale_v, a0, v1, phase)
			var n00 := (p00 - center).normalized()
			var n10 := (p10 - center).normalized()
			var n11 := (p11 - center).normalized()
			var n01 := (p01 - center).normalized()
			_emit_quad(st, p00, p10, p11, p01, n00, n10, n11, n01)


static func _dome_pt(center: Vector3, scale_v: Vector3, a: float, elev: float, phase: float) -> Vector3:
	var bump := 1.0 + 0.13 * sin(a * 3.0 + phase) * cos(elev * 2.0) + 0.08 * cos(a * 5.0 - phase * 1.3)
	var c := cos(elev)
	return center + Vector3(cos(a) * c * scale_v.x, sin(elev) * scale_v.y, sin(a) * c * scale_v.z) * bump


func _build_palm_trunk_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	const SEGS := 6
	const RINGS := 8
	for r: int in RINGS:
		var t0 := float(r) / float(RINGS)
		var t1 := float(r + 1) / float(RINGS)
		var rad0 := lerpf(1.35, 0.52, t0) * (1.0 + 0.06 * sin(t0 * PI * 14.0))
		var rad1 := lerpf(1.35, 0.52, t1) * (1.0 + 0.06 * sin(t1 * PI * 14.0))
		# Graceful tropical curve leaning toward +Z; total horizontal offset at y=1 is 0.24 * height/trunk_r.
		# Since trunk_basis scales XZ by trunk_r and Y by height, we keep the curve proportional to Y/XZ ratio
		# by leaning along +Z in normalized local coordinates.
		var curve0 := pow(t0, 1.55) * 8.0
		var curve1 := pow(t1, 1.55) * 8.0
		for s: int in SEGS:
			var u0 := float(s) / float(SEGS)
			var u1 := float(s + 1) / float(SEGS)
			var a0 := u0 * TAU
			var a1 := u1 * TAU
			var p00 := Vector3(cos(a0) * rad0, t0, curve0 + sin(a0) * rad0)
			var p10 := Vector3(cos(a1) * rad0, t0, curve0 + sin(a1) * rad0)
			var p11 := Vector3(cos(a1) * rad1, t1, curve1 + sin(a1) * rad1)
			var p01 := Vector3(cos(a0) * rad1, t1, curve1 + sin(a0) * rad1)
			var n0 := Vector3(cos(a0), 0.1, sin(a0)).normalized()
			var n1 := Vector3(cos(a1), 0.1, sin(a1)).normalized()
			_emit_quad_uv(st, p00, p10, p11, p01, n0, n1, n1, n0, Vector2(u0, t0), Vector2(u1, t0), Vector2(u1, t1), Vector2(u0, t1))

	return st.commit()


func _build_palm_frond_crown_mesh() -> ArrayMesh:
	# Radial crown of 10 arched, V-folded tropical palm fronds.
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	const FRONDS := 10
	const SEGMENTS := 5
	for f: int in FRONDS:
		var upper := f >= 6
		var ang := (float(f) / float(FRONDS)) * TAU + (0.28 if upper else 0.0)
		var dir := Vector3(sin(ang), 0.0, cos(ang))
		var side := Vector3(cos(ang), 0.0, -sin(ang))
		var frond_len := 0.88 if upper else 1.25
		var lift := 0.58 if upper else 0.34
		var droop := 0.42 if upper else 0.68

		for s: int in SEGMENTS:
			var t0 := float(s) / float(SEGMENTS)
			var t1 := float(s + 1) / float(SEGMENTS)
			var spine0 := dir * (t0 * frond_len) + Vector3(0.0, sin(t0 * PI * 0.72) * lift - t0 * t0 * droop, 0.0)
			var spine1 := dir * (t1 * frond_len) + Vector3(0.0, sin(t1 * PI * 0.72) * lift - t1 * t1 * droop, 0.0)
			var w0 := sin(clampf(t0, 0.04, 0.98) * PI) * 0.24
			var w1 := sin(clampf(t1, 0.04, 0.98) * PI) * 0.24
			var fold0 := Vector3(0.0, -w0 * 0.35, 0.0)
			var fold1 := Vector3(0.0, -w1 * 0.35, 0.0)

			var l0 := spine0 - side * w0 + fold0
			var l1 := spine1 - side * w1 + fold1
			var r0 := spine0 + side * w0 + fold0
			var r1 := spine1 + side * w1 + fold1

			var nl := (Vector3.UP * 0.85 - side * 0.45).normalized()
			var nr := (Vector3.UP * 0.85 + side * 0.45).normalized()
			# Left & right halves of the arched V-frond (double-sided for underside visibility).
			_emit_double_quad(st, l0, spine0, spine1, l1, nl)
			_emit_double_quad(st, spine0, r0, r1, spine1, nr)

	return st.commit()


func _build_fern_mesh() -> ArrayMesh:
	# Lush rosette of 7 arched riverbank fern fronds.
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	const FRONDS := 7
	const SEGS := 4
	for f: int in FRONDS:
		var ang := (float(f) / float(FRONDS)) * TAU + float(f % 2) * 0.18
		var dir := Vector3(sin(ang), 0.0, cos(ang))
		var side := Vector3(cos(ang), 0.0, -sin(ang))
		var f_len := 0.72 + float(f % 3) * 0.14
		var rise := 0.52 + float(f % 2) * 0.16

		for s: int in SEGS:
			var t0 := float(s) / float(SEGS)
			var t1 := float(s + 1) / float(SEGS)
			var p0 := dir * (t0 * f_len) + Vector3(0.0, sin(t0 * PI * 0.78) * rise, 0.0)
			var p1 := dir * (t1 * f_len) + Vector3(0.0, sin(t1 * PI * 0.78) * rise, 0.0)
			var w0 := sin(clampf(t0, 0.06, 0.96) * PI) * 0.21
			var w1 := sin(clampf(t1, 0.06, 0.96) * PI) * 0.21
			var n := (Vector3.UP * 0.82 + dir * 0.35).normalized()
			_emit_double_quad(st, p0 - side * w0, p0 + side * w0, p1 + side * w1, p1 - side * w1, n)

	return st.commit()


func _build_rock_mesh() -> ArrayMesh:
	# Organic volcanic basalt boulder / cliff block with smooth-blended normals.
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	const SEGS := 11
	const RINGS := 6
	for r: int in RINGS:
		var v0 := float(r) / float(RINGS) * PI - PI * 0.5
		var v1 := float(r + 1) / float(RINGS) * PI - PI * 0.5
		for s: int in SEGS:
			var a0 := float(s) / float(SEGS) * TAU
			var a1 := float(s + 1) / float(SEGS) * TAU
			var p00 := _rock_pt(a0, v0)
			var p10 := _rock_pt(a1, v0)
			var p11 := _rock_pt(a1, v1)
			var p01 := _rock_pt(a0, v1)
			var fn := (p10 - p00).cross(p01 - p00).normalized()
			if fn.dot(p00 + p10 + p11 + p01) < 0.0:
				fn = -fn
			var n00 := p00.normalized().lerp(fn, 0.45).normalized()
			var n10 := p10.normalized().lerp(fn, 0.45).normalized()
			var n11 := p11.normalized().lerp(fn, 0.45).normalized()
			var n01 := p01.normalized().lerp(fn, 0.45).normalized()
			_emit_quad(st, p00, p10, p11, p01, n00, n10, n11, n01)

	return st.commit()


static func _rock_pt(a: float, elev: float) -> Vector3:
	var c := cos(elev)
	var d := Vector3(cos(a) * c, sin(elev), sin(a) * c)
	var crag := (
		0.92
		+ 0.14 * sin(a * 3.0 + elev * 2.0)
		+ 0.09 * cos(a * 5.0 - elev * 3.0)
		+ 0.06 * sin(a * 2.0 - elev * 5.0)
	)
	var p := d * crag
	# Gently flatten top & bottom for stepped basalt ledge readability.
	p.y = clampf(p.y * 0.92, -0.78, 0.80)
	return p


func _build_stepping_stone_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	const SEGS := 8
	var top_center := Vector3(0.0, 0.14, 0.0)
	var bot_center := Vector3(0.0, -0.35, 0.0)
	for s: int in SEGS:
		var a0 := float(s) / float(SEGS) * TAU
		var a1 := float(s + 1) / float(SEGS) * TAU
		var r0 := 0.92 + 0.11 * sin(a0 * 3.0 + 0.5)
		var r1 := 0.92 + 0.11 * sin(a1 * 3.0 + 0.5)
		var t0 := Vector3(cos(a0) * r0 * 0.92, 0.12, sin(a0) * r0 * 0.92)
		var t1 := Vector3(cos(a1) * r1 * 0.92, 0.12, sin(a1) * r1 * 0.92)
		var b0 := Vector3(cos(a0) * r0, -0.32, sin(a0) * r0)
		var b1 := Vector3(cos(a1) * r1, -0.32, sin(a1) * r1)

		# Flat top cap (CW viewed from +Y)
		st.set_normal(Vector3.UP)
		st.add_vertex(top_center)
		st.set_normal(Vector3.UP)
		st.add_vertex(t0)
		st.set_normal(Vector3.UP)
		st.add_vertex(t1)

		# Beveled sides
		var n0 := Vector3(cos(a0), 0.25, sin(a0)).normalized()
		var n1 := Vector3(cos(a1), 0.25, sin(a1)).normalized()
		_emit_quad(st, b0, b1, t1, t0, n0, n1, n1, n0)

		# Bottom cap (CW viewed from -Y)
		st.set_normal(Vector3.DOWN)
		st.add_vertex(bot_center)
		st.set_normal(Vector3.DOWN)
		st.add_vertex(b1)
		st.set_normal(Vector3.DOWN)
		st.add_vertex(b0)

	return st.commit()


static func _emit_quad(
	st: SurfaceTool,
	p00: Vector3,
	p10: Vector3,
	p11: Vector3,
	p01: Vector3,
	n00: Vector3,
	n10: Vector3,
	n11: Vector3,
	n01: Vector3
) -> void:
	st.set_normal(n00)
	st.add_vertex(p00)
	st.set_normal(n10)
	st.add_vertex(p10)
	st.set_normal(n11)
	st.add_vertex(p11)

	st.set_normal(n00)
	st.add_vertex(p00)
	st.set_normal(n11)
	st.add_vertex(p11)
	st.set_normal(n01)
	st.add_vertex(p01)


static func _emit_quad_uv(
	st: SurfaceTool,
	p00: Vector3,
	p10: Vector3,
	p11: Vector3,
	p01: Vector3,
	n00: Vector3,
	n10: Vector3,
	n11: Vector3,
	n01: Vector3,
	uv00: Vector2,
	uv10: Vector2,
	uv11: Vector2,
	uv01: Vector2
) -> void:
	st.set_normal(n00)
	st.set_uv(uv00)
	st.add_vertex(p00)
	st.set_normal(n10)
	st.set_uv(uv10)
	st.add_vertex(p10)
	st.set_normal(n11)
	st.set_uv(uv11)
	st.add_vertex(p11)

	st.set_normal(n00)
	st.set_uv(uv00)
	st.add_vertex(p00)
	st.set_normal(n11)
	st.set_uv(uv11)
	st.add_vertex(p11)
	st.set_normal(n01)
	st.set_uv(uv01)
	st.add_vertex(p01)


static func _emit_double_quad(
	st: SurfaceTool,
	p00: Vector3,
	p10: Vector3,
	p11: Vector3,
	p01: Vector3,
	n: Vector3
) -> void:
	_emit_quad(st, p00, p10, p11, p01, n, n, n, n)
	_emit_quad(st, p00, p01, p11, p10, -n, -n, -n, -n)
