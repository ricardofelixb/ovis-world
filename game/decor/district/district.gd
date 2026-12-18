extends Node3D

# Dimensions in metres above the road datum. The two missing rows are the estuary.
const STREET := -160.0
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
enum { FACADE, DRUM, METAL, STRIP, BEACON, ROAD, WATER, TRAIN, AIRCRAFT, RIDGE }

var _finish := ShaderMaterial.new()
var _rng := RandomNumberGenerator.new()
var _frames: Array[Transform3D] = []
var _traits := PackedColorArray()
var _cylinders: Array[Transform3D] = []
var _round_traits := PackedColorArray()


func set_hour(hour: float) -> void:
	_finish.set_shader_parameter(&"hour", fposmod(hour, 24.0))


func set_rain(amount: float) -> void:
	_finish.set_shader_parameter(&"rain", clampf(amount, 0.0, 1.0))


func set_reduced_motion(enabled: bool) -> void:
	_finish.set_shader_parameter(&"still", enabled)


func _init() -> void:
	_finish.shader = preload("district.gdshader")


func _ready() -> void:
	_rng.seed = 410719
	_blocks()
	_waterfront()
	_batch("Quays", BoxMesh.new(), _frames, _traits)
	var drum := CylinderMesh.new()
	drum.height = 1.0
	drum.radial_segments = 24
	drum.rings = 0
	_batch("Rotundas", drum, _cylinders, _round_traits)
	var range_mesh := BoxMesh.new()
	range_mesh.subdivide_width = 768
	for layer: int in 2:
		var radius := 2570.0 + layer * 610.0
		for side: int in 4:
			var yaw := side * PI / 2.0
			_part(Vector3(0, 75, radius).rotated(Vector3.UP, yaw), Vector3(radius * 2.01, 560, 4), RIDGE, layer, yaw)
	_batch("Foothills", range_mesh, _frames, _traits)


func _batch(label: String, shape: Mesh, frames: Array[Transform3D], traits: PackedColorArray) -> void:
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
	batch.multimesh = mesh
	batch.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	batch.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	batch.material_override = _finish
	add_child(batch)
	frames.clear()
	traits.clear()


func _part(p: Vector3, size: Vector3, kind: int, key := 0.0, yaw := 0.0, taper := 0.0, rake := 0.0) -> void:
	var frame := Transform3D(Basis(Vector3.UP, yaw).scaled_local(size), p + Vector3.UP * STREET)
	var traits := Color(kind, key, taper, rake)
	if kind == DRUM:
		_cylinders.append(frame)
		_round_traits.append(traits)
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
				var peak := _rng.randf_range(90, 254) * smoothstep(2550, 1200, radius)
				var h := maxf(42, peak)
				_part(p + Vector3.UP * h * 0.5, Vector3(_rng.randf_range(36, 69), h, 51), FACADE, _rng.randf(), yaw)
				_part(p + Vector3.UP * h, Vector3(27, _rng.randf_range(8, 37), 32), METAL, key, yaw)
				if near:
					_part(p + Vector3.UP * 12, Vector3(83, 24, 83), FACADE, key, yaw)
			else:
				var scale := 47 if near else 72
				for i: int in (4 if near else 1):
					var offset := Vector3(i % 2 - 0.5, 0, floorf(i * 0.5) - 0.5) * 48 if near else Vector3.ZERO
					var h := 13 + pow(_rng.randf(), 2) * (112 if radius > 200 else 57)
					if row == -2 and absi(column) <= 1:
						h *= 0.36
					var lot := p + offset
					var w := scale * _rng.randf_range(0.55, 0.92)
					_part(lot + Vector3.UP * h * 0.5, Vector3(w, h, scale * 0.82), FACADE, _rng.randf(), yaw)
					if near:
						_roof(lot + Vector3.UP * h, yaw, w)


func _roof(p: Vector3, yaw: float, w: float) -> void:
	_part(p + Vector3.UP * 1.1, Vector3(w * 0.56, 2.2, 17), METAL, 0.3, yaw)
	for i: int in 4:
		var vent := Vector3(_rng.randf_range(-w, w) * 0.24, 2.5, i * 4 - 6)
		_part(p + vent.rotated(Vector3.UP, yaw), Vector3(4, 1.8, 3), METAL, _rng.randf(), yaw)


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
			_part(top, Vector3(12, 24, 12), STRIP, 0.67, yaw)
			_part(top, Vector3(4, 52, 4), METAL)
			_part(top + Vector3.UP * 30, Vector3(1, 46, 1), METAL)
			top.y += 53
		1: # Curved curtain wall, offset mechanical spine.
			_part(p + Vector3.UP * h / 2, Vector3(62, h, 53), DRUM, key, yaw, 0.22)
			_part(p + Vector3(19, h / 2, 0), Vector3(14, h + 13, 23), METAL, key, yaw)
			for i: int in 3:
				_part(top - Vector3.UP * (i * 4 + 1), Vector3(50, 1, 43), DRUM, 1.1)
			top += Vector3(19, 7, 0)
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
					var frame := Basis(Vector3.RIGHT, atan2(cable.z, cable.y))
					_frames.append(Transform3D(frame.scaled_local(Vector3(0.47, cable.length(), 0.47)), pier + cable / 2 + Vector3.UP * STREET))
					_traits.append(Color(STRIP, 0.25, 0, 0))
	_part(Vector3(0, 12, -307), Vector3(4200, 2, 7), METAL, 0.65)
	for i: int in range(-41, 42):
		_part(Vector3(50 * i, 5, -307), Vector3(2, 12, 3), METAL)
	for car: int in 7:
		_part(Vector3(car * 18 - 54, 15, -307), Vector3(17.5, 4, 3), TRAIN)
	_part(Vector3(0, 346, -1150), Vector3(3, 2, 2), AIRCRAFT)
