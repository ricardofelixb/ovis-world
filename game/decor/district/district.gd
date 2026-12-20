extends Node3D

# Dimensions in metres above the road datum. The two missing rows are the estuary.
const STREET := -160.0
# The main view and probes see the skyline; office-only mirrors do not.
const DISTRICT_LAYER := 1 << 5
const CROSSINGS := [-1728, -1216, -704, -64, 448, 1088, 1728]
# Block -> height and crown. Keep a low fan between the lift and the water.
const ANCHORS := {
	Vector2i(-3, -2): [272, 0], Vector2i(2, -2): [205, 1],
	Vector2i(-2, -5): [306, 2], Vector2i(1, -6): [390, 0],
	Vector2i(3, -5): [251, 3], Vector2i(-5, -6): [342, 4],
	Vector2i(4, 1): [322, 4], Vector2i(3, -1): [248, 2],
	Vector2i(-3, 1): [241, 3], Vector2i(-5, -1): [356, 1],
	Vector2i(1, 3): [264, 2], Vector2i(-2, 4): [313, 0]
}
# INSTANCE_CUSTOM.x tags shared with district.gdshader.
enum { FACADE, DRUM, METAL, STRIP, BEACON, ROAD, WATER, TRAIN, AIRCRAFT, RIDGE, CANOPY }

var _heights := Image.create_empty(1024, 1024, false, Image.FORMAT_R8)
var _finish := ShaderMaterial.new()
var _rng := RandomNumberGenerator.new()
var _frames: Array[Transform3D] = []
var _traits := PackedColorArray()
var _cylinders: Array[Transform3D] = []
var _round_traits := PackedColorArray()
var _transit_frames: Array[Transform3D] = []
var _transit_traits := PackedColorArray()
var _promenade_chunks: Array[MultiMeshInstance3D] = []
var _low_detail := false
var _hour := 23.0
var _rain := 0.0
var _cloud := 0.0
var _sun_direction := Vector3.ZERO


func _sync_atmosphere() -> void:
	var noon := 12.0 - absf(_hour - 12.0)
	var daylight := smoothstep(4.7, 7.8, noon)
	var dusk := 4.0 * daylight * (1.0 - daylight) * (1.0 - maxf(_cloud, _rain))
	var busy := smoothstep(5.0, 8.0, _hour) * (1.0 - smoothstep(22.0, 25.0, _hour)) + 0.26 * (1.0 - smoothstep(0.0, 2.0, _hour))
	var light_dir := _sun_direction if _sun_direction.length() > 0.5 else Vector3(sin(_hour * 0.262), 0.34 + daylight * 0.54, 0.68).normalized()
	_finish.set_shader_parameter(&"daylight_u", daylight)
	_finish.set_shader_parameter(&"dusk_u", dusk)
	_finish.set_shader_parameter(&"busy_u", busy)
	_finish.set_shader_parameter(&"light_dir_u", light_dir)


func set_hour(hour: float) -> void:
	_hour = fposmod(hour, 24.0)
	_finish.set_shader_parameter(&"hour", _hour)
	_sync_atmosphere()


func set_rain(amount: float) -> void:
	_rain = clampf(amount, 0.0, 1.0)
	_finish.set_shader_parameter(&"rain", _rain)
	_sync_atmosphere()


func set_sky(sun: Vector3, cloud: float, reduce_flashes: bool) -> void:
	_sun_direction = sun
	_cloud = cloud
	_finish.set_shader_parameter(&"sun_direction", sun)
	_finish.set_shader_parameter(&"cloud", cloud)
	_finish.set_shader_parameter(&"dim", reduce_flashes)
	_sync_atmosphere()


func set_reduced_motion(enabled: bool) -> void:
	_finish.set_shader_parameter(&"still", enabled)


func set_low_detail(enabled: bool) -> void:
	_low_detail = enabled
	_finish.set_shader_parameter(&"low_detail", enabled)
	for chunk in _promenade_chunks:
		chunk.visible = not enabled


func _init() -> void:
	_finish.shader = preload("district.gdshader")
	_sync_atmosphere()


func _ready() -> void:
	_rng.seed = 410719
	_blocks()
	_waterfront()
	_finish.set_shader_parameter(&"heights", ImageTexture.create_from_image(_heights))
	_heights = null
	var box_mesh := BoxMesh.new()
	_batch_spatial("Quays", box_mesh, _frames, _traits)
	if not _transit_frames.is_empty():
		_batch("Transit", box_mesh, _transit_frames, _transit_traits, AABB(Vector3(-3000, -200, -1300), Vector3(6000, 700, 1400)))
	var drum := CylinderMesh.new()
	drum.height = 1.0
	drum.radial_segments = 24
	drum.rings = 0
	_batch_spatial("Rotundas", drum, _cylinders, _round_traits)
	_promenades()
	var range_mesh := BoxMesh.new()
	range_mesh.subdivide_width = 256
	for side: int in 4:
		var yaw := side * PI / 2.0
		for layer: int in 2:
			var radius := 2570.0 + layer * 610.0
			_part(Vector3(0, 75, radius).rotated(Vector3.UP, yaw), Vector3(radius * 2.01, 560, 4), RIDGE, layer, yaw)
		_batch("Foothills_%d" % side, range_mesh, _frames, _traits)


func _batch_spatial(label: String, shape: Mesh, frames: Array[Transform3D], traits: PackedColorArray) -> void:
	# Four quadrants around the studio let frustum and occlusion culling drop
	# off-axis city geometry without inflating draw calls.
	var cell_frames: Dictionary[Vector2i, Array] = {}
	var cell_traits: Dictionary[Vector2i, PackedColorArray] = {}
	for i: int in frames.size():
		var origin := frames[i].origin
		var key := Vector2i(1 if origin.x >= 0.0 else -1, 1 if origin.z >= 0.0 else -1)
		if not cell_frames.has(key):
			cell_frames[key] = []
			cell_traits[key] = PackedColorArray()
		cell_frames[key].append(frames[i])
		cell_traits[key].append(traits[i])
	frames.clear()
	traits.clear()
	for key: Vector2i in cell_frames:
		var bucket_frames: Array[Transform3D] = []
		bucket_frames.assign(cell_frames[key])
		_batch("%s_%d_%d" % [label, key.x, key.y], shape, bucket_frames, cell_traits[key])


func _batch(label: String, shape: Mesh, frames: Array[Transform3D], traits: PackedColorArray, bounds := AABB()) -> void:
	var mesh := MultiMesh.new()
	mesh.transform_format = MultiMesh.TRANSFORM_3D
	mesh.use_custom_data = true
	mesh.mesh = shape
	mesh.instance_count = frames.size()
	for i: int in frames.size():
		mesh.set_instance_transform(i, frames[i])
		mesh.set_instance_custom_data(i, traits[i])
	var batch := MultiMeshInstance3D.new()
	batch.name = label
	batch.layers = DISTRICT_LAYER
	batch.multimesh = mesh
	if bounds.has_volume():
		batch.custom_aabb = bounds
	batch.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	batch.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	batch.material_override = _finish
	if label.begins_with("Promenades_"):
		batch.visible = not _low_detail
		_promenade_chunks.append(batch)
	add_child(batch)
	frames.clear()
	traits.clear()


func _part(p: Vector3, size: Vector3, kind: int, key := 0.0, yaw := 0.0, taper := 0.0, rake := 0.0) -> void:
	var frame := Transform3D(Basis(Vector3.UP, yaw).scaled_local(size), p + Vector3.UP * STREET)
	var traits := Color(kind, key, taper, rake)
	# Coarse roof heights for contact shade and sun occlusion, 4 m per texel.
	if kind <= DRUM and size.y > 5:
		var centre := Vector2(p.x, p.z) / 4 + Vector2(512, 512)
		var extent := Vector2(size.x, size.z) * (0.18 if kind == DRUM else 0.22)
		_heights.fill_rect(Rect2i(Rect2(centre - extent / 2, extent)), Color((p.y + size.y / 2) / 450, 0, 0))
	if kind == DRUM:
		_cylinders.append(frame)
		_round_traits.append(traits)
	elif kind == TRAIN or kind == AIRCRAFT:
		_transit_frames.append(frame)
		_transit_traits.append(traits)
	else:
		_frames.append(frame)
		_traits.append(traits)


func _blocks() -> void:
	for row: int in range(-17, 18):
		if row == -4 or row == -3:
			continue
		for column: int in range(-17, 18):
			var site := Vector2i(column, row)
			if site == Vector2i.ZERO:
				continue
			var p := Vector3(column * 128, 0, row * 128)
			var radius := p.length()
			_part(p - Vector3.UP * 2, Vector3(108, 4, 108), METAL)
			var near := radius < 860.0
			var key := _rng.randf()
			var yaw := _rng.randf_range(-0.14, 0.14) if near else _rng.randf_range(-0.45, 0.45)
			if ANCHORS.has(site):
				var design: Array = ANCHORS[site]
				var height: int = design[0]
				var crown: int = design[1]
				_landmark(p, height, crown, yaw, key)
			elif radius > 310 and key < 0.32:
				var peak := _rng.randf_range(100, 347) * (1.0 - smoothstep(1280, 2600, radius))
				var h := maxf(42, peak * (0.66 if near else 1.0))
				if column == 3 and row == 0:
					h = 68.0
				var w := _rng.randf_range(36, 69)
				var finish := _rng.randf()
				var crown := _rng.randf_range(8, 37)
				var shape := DRUM if key < 0.06 and radius < 1350 else FACADE
				_part(p + Vector3.UP * h * 0.5, Vector3(w, h, 51), shape, finish, yaw, key * 0.44)
				var roof := p + Vector3.UP * h
				_part(roof, Vector3(w * 0.68, crown, 32), shape, finish, yaw)
				_part(roof + Vector3.UP * crown / 2, Vector3(w * 0.43, 7, 21), METAL, key, yaw)
				if key > 0.21:
					_part(roof + Vector3.UP * 12, Vector3(1, 49, 1), METAL)
					_part(roof + Vector3.UP * 37, Vector3(2, 2, 2), BEACON, finish)
				elif key > 0.09:
					_part(roof, Vector3(w * 0.98, 0.84, 50), STRIP, finish, yaw)
				if near:
					_part(p + Vector3.UP * 12, Vector3(83, 24, 83), FACADE, key, yaw)
			else:
				var scale := 47 if near else 72
				for i: int in (4 if near else 1):
					var offset := Vector3(i % 2 - 0.5, 0, floorf(i * 0.5) - 0.5) * 48 if near else Vector3.ZERO
					var h := 13 + pow(_rng.randf(), 2) * (112 if radius > 200 else 57)
					if row == -2 and absi(column) <= 1:
						h *= 0.36
					if row == -2 and column == 0 and i % 2 == 0:
						h *= 0.23 # Low market sheds keep the bridge landing visible.
					if radius < 300 and column != 0:
						h *= 0.42 + 0.45 * i / 3
					var lot := p + offset
					var w := scale * _rng.randf_range(0.55, 0.92)
					_part(lot + Vector3.UP * h * 0.5, Vector3(w, h, scale * 0.82), FACADE, _rng.randf(), yaw)
					if near:
						_roof(lot + Vector3.UP * h, yaw, w)


func _roof(p: Vector3, yaw: float, w: float) -> void:
	var style := fmod(w, 1.0)
	var rise := 1.5 + style * 5
	var plant := Vector3(w * 0.56, rise, 17)
	if style < 0.32:
		plant = Vector3(w * 0.38, rise, 26)
	elif style > 0.61:
		plant = Vector3(w * 0.74, rise, 8)
	_part(p + Vector3.UP * rise / 2, plant, METAL, style, yaw)
	if style > 0.78:
		var eave := Vector3(0, -0.7, 19.4).rotated(Vector3.UP, yaw)
		_part(p + eave, Vector3(w, 0.32, 0.42), STRIP, style, yaw)
	elif style < 0.3:
		_part(p + Vector3(4, 6, 3), Vector3(1, 15, 1), METAL)
	for side: int in [-1, 1]:
		var ledge := Vector3(0, 0.4, side * 18).rotated(Vector3.UP, yaw)
		_part(p + ledge, Vector3(w, 1.1, 0.6), METAL, 0.86, yaw)
	for i: int in 4:
		var vent := Vector3(_rng.randf_range(-1, 1) * (plant.x / 2 - 2), rise + 0.6, (i - 1.5) * plant.z * 0.21)
		_part(p + vent.rotated(Vector3.UP, yaw), Vector3(3, 1.8, 2), METAL, _rng.randf(), yaw)
	if style > 0.61:
		for side: int in [-1, 1]:
			var panels := Vector3(0, 0.5, side * 11).rotated(Vector3.UP, yaw)
			_part(p + panels, Vector3(w * 0.66, 1, 6), METAL, 0.08, yaw)


func _landmark(p: Vector3, h: float, design: int, yaw: float, key: float) -> void:
	_part(p + Vector3.UP * 13, Vector3(89, 26, 85), FACADE, key, yaw)
	var top := p + Vector3.UP * h
	match design:
		0: # Stepped limestone shoulders, illuminated lantern and telescoping needle.
			for tier: int in 5:
				var w := 62.0 - 10 * tier
				var y := h - 18 * (4 - tier)
				_part(p + Vector3.UP * y / 2, Vector3(w, y, w), FACADE, 0.85, yaw)
				_part(p + Vector3.UP * y, Vector3(w + 1, 1.2, w + 1), STRIP, 0.83, yaw)
			_part(top, Vector3(12, 24, 12), STRIP, 0.83, yaw)
			for i: int in 7:
				var post := Vector3(i * 2 - 6, 6, 6).rotated(Vector3.UP, yaw)
				_part(top + post, Vector3(0.74, 14, 1.2), METAL, key, yaw)
			_part(top, Vector3(4, 52, 4), METAL)
			_part(top + Vector3.UP * 30, Vector3(1, 46, 1), METAL)
			top.y += 53
		1: # Curved curtain wall, offset mechanical spine.
			_part(p + Vector3.UP * h / 2, Vector3(62, h, 53), DRUM, key, yaw, 0.22)
			_part(p + Vector3(24, h / 2, 0), Vector3(16, h + 13, 13), METAL, key, yaw)
			for i: int in 3:
				_part(top - Vector3.UP * (i * 4 + 1), Vector3(50, 1, 43), DRUM, 1.1)
			top += Vector3(24, 7, 0)
		2: # Two raked sails meeting at a dark service core.
			for signum: int in [-1, 1]:
				var base := p + Vector3(14 * signum, h * 0.5, 0).rotated(Vector3.UP, yaw)
				_part(base, Vector3(28, h, 58), FACADE, 0.22, yaw, 0.14, signum * 51.0)
			_part(p + Vector3.UP * h / 2, Vector3(6, h + 24, 34), METAL, key, yaw)
			top += Vector3(12, 26, 0).rotated(Vector3.UP, yaw)
		3: # Paired residential slabs and a two-storey garden link.
			for signum: int in [-1, 1]:
				var y := h - (24 if signum < 0 else 0)
				var base := p + Vector3(23 * signum, y / 2, 0).rotated(Vector3.UP, yaw)
				_part(base, Vector3(29, y, 44), FACADE, 0.51, yaw)
				_part(base + Vector3.UP * y / 2, Vector3(31, 2, 46), STRIP, 0.32, yaw)
			_part(top - Vector3.UP * 48, Vector3(72, 9, 24), FACADE, key, yaw)
			top += Vector3(23, 2, 0).rotated(Vector3.UP, yaw)
		4: # Splayed bronze fins step down the western elevation.
			for i: int in 6:
				var y := h - i * i * 3.6
				var base := p + Vector3(30 - 12 * i, y / 2, 0).rotated(Vector3.UP, yaw)
				_part(base, Vector3(12, y, 36 + i * 3), FACADE, 0.74, yaw)
				_part(base + Vector3.UP * y / 2, Vector3(12, 2, 38 + i * 3), STRIP, 0.8, yaw)
			top += Vector3(30, 1, 0).rotated(Vector3.UP, yaw)
	_part(top + Vector3.UP, Vector3(2, 2, 2), BEACON, key)


func _promenades() -> void:
	for row: int in range(-5, 6):
		if row == -4 or row == -3:
			continue
		for column: int in range(-6, 7):
			if column == 0 and row == 0:
				continue
			var origin := Vector3(column * 128, 3, row * 128)
			var yaw := 0.0 if row == -5 else _rng.randi_range(0, 3) * PI / 2
			for tree: int in 10:
				var offset := Vector3(tree * 10 - 45, 0, 49).rotated(Vector3.UP, yaw)
				var size := _rng.randf_range(3.8, 7.3)
				_part(origin + offset, Vector3(size, size + 1, size), CANOPY, _rng.randf())
	var crown := SphereMesh.new()
	crown.radial_segments = 7
	crown.rings = 3
	_batch_spatial("Promenades", crown, _frames, _traits)


func _waterfront() -> void:
	_part(Vector3(0, -4, -448), Vector3(4500, 1, 256), WATER)
	for i: int in range(-18, 18):
		var axis := 128.0 * i + 64
		if axis != -448:
			_part(Vector3(0, -1, axis), Vector3(4500, 1.5, 24), ROAD, _rng.randf())
		for end: Vector2 in [Vector2(-1410, 1668), Vector2(962, 2564)]:
			_part(Vector3(axis, -1.2, end.x), Vector3(end.y, 1.5, 24), ROAD, _rng.randf(), PI / 2)
	for x: int in CROSSINGS:
		_part(Vector3(x, -1, -448), Vector3(257, 2, 22), ROAD, 0.4, PI / 2)
		for side: int in [-1, 1]:
			var foot := Vector3(x + side * 10, 0, -448)
			_part(foot, Vector3(1, 1, 256), STRIP, 0.72)
			for span: int in [-1, 1]:
				var pier := foot + Vector3(0, 0, span * 62)
				_part(pier + Vector3.UP * 24, Vector3(3, 60, 4), METAL, 0.7)
				_part(pier + Vector3.UP * 55, Vector3(1.5, 2, 2), BEACON)
				for j: int in range(-6, 7):
					var cable := Vector3(0, 51, j * 10)
					var frame := Basis(Vector3.RIGHT, atan2(-cable.z, cable.y))
					_frames.append(Transform3D(frame.scaled_local(Vector3(0.47, cable.length(), 0.47)), pier + cable / 2 + Vector3.UP * STREET))
					_traits.append(Color(STRIP, 0.25, 0, 0))
	for bank: int in [-588, -308]:
		for i: int in range(-48, 49):
			if absi(posmod(i * 27, 128) - 64) < 13:
				continue
			var lamp := Vector3(i * 27, 0, bank)
			_part(lamp + Vector3.UP * 3, Vector3(0.36, 6, 0.36), METAL)
			_part(lamp + Vector3.UP * 6, Vector3(1.45, 1, 1.45), STRIP, 0.9)
	_part(Vector3(0, 12, -307), Vector3(4200, 2, 7), METAL, 0.65)
	for i: int in range(-33, 33):
		_part(Vector3(64 * i + 32, 5, -307), Vector3(2, 12, 3), METAL)
	for car: int in 7:
		_part(Vector3(car * 18 - 54, 15, -307), Vector3(17.5, 4, 3), TRAIN)
	_part(Vector3(0, 346, -1150), Vector3(3, 2, 2), AIRCRAFT)
