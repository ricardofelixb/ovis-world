extends MeshInstance3D

# Each row of the strip rises from where the source was when it was emitted.
# Row zero follows the rim every frame; the rest sample at a fixed cadence.
const ROWS := 32
var _step: float
var _smoke: bool
var _remaining := 0.0
var _origins := PackedVector4Array()
var _mist := ShaderMaterial.new()
var _clock := 0.0
var _partial := 0.0


func _init(smoke := false) -> void:
	_smoke = smoke
	_step = 0.11 if smoke else 0.065
	var strip := QuadMesh.new()
	strip.subdivide_depth = ROWS - 2 + 4 # Extra segments at the hot rim or ember.
	strip.subdivide_width = 2
	mesh = strip
	layers = 2
	cast_shadow = SHADOW_CASTING_SETTING_OFF
	gi_mode = GI_MODE_DISABLED
	# Include steam left over the coaster while the mug moves to the mouth.
	extra_cull_margin = 0.8
	_mist.shader = preload("vapour.gdshader")
	_mist.set_shader_parameter(&"smoke", smoke)
	material_override = _mist


func _ready() -> void:
	_clock = fposmod(global_position.dot(Vector3(7.1, 2.3, 4.7)), TAU)
	if _smoke:
		set_process(false) # Sampled directly after the hand pose.
	else:
		process_priority = 1 # Sample after the cast poses the mug.
		visibility_changed.connect(_restart)
		_restart()


func _restart() -> void:
	set_process(is_visible_in_tree())
	_origins.clear()
	if is_processing():
		_process(0.0)


func _process(delta: float) -> void:
	advance(delta, 1.0)


func advance(delta: float, strength: float) -> bool:
	_remaining = ROWS * _step if strength > 0.0 else _remaining - delta
	var p := global_position
	var source := Vector4(p.x, p.y, p.z, strength)
	if _origins.is_empty():
		_origins.resize(ROWS)
		_origins.fill(Vector4(p.x, p.y, p.z, 0.0) if _smoke else source)
	_partial += delta
	# Keep catch-up bounded even after a long pause.
	for i in mini(ROWS, floori(_partial / _step)):
		var weight := clampf((_partial - _step * (i + 1)) / delta, 0.0, 1.0)
		_origins.insert(1, source.lerp(_origins[0], weight))
		_origins.resize(ROWS)
	_partial = fmod(_partial, _step)
	_origins[0] = source
	_clock += delta
	_mist.set_shader_parameter(&"origins", _origins)
	_mist.set_shader_parameter(&"clock", Vector2(_clock, _partial / _step))
	return _remaining > 0.0
