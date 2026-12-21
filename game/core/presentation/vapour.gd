extends MeshInstance3D

# Each row of the strip rises from where the source was when it was emitted.
# Row zero follows the rim every frame; the rest sample at a fixed cadence.
const ROWS := 32
const STEP := 0.065
var _origins := PackedVector4Array()
var _mist := ShaderMaterial.new()
var _clock := 0.0
var _partial := 0.0


func _init() -> void:
	var strip := QuadMesh.new()
	strip.subdivide_depth = ROWS - 2
	mesh = strip
	layers = 2
	cast_shadow = SHADOW_CASTING_SETTING_OFF
	gi_mode = GI_MODE_DISABLED
	# Include steam left over the coaster while the mug moves to the mouth.
	extra_cull_margin = 0.8
	_mist.shader = preload("vapour.gdshader")
	material_override = _mist
	process_priority = 1 # Sample after the cast poses the mug.
	visibility_changed.connect(_restart)


func _ready() -> void:
	_clock = fposmod(global_position.dot(Vector3(7.1, 2.3, 4.7)), TAU)
	_restart()


func _restart() -> void:
	set_process(is_visible_in_tree())
	_origins.clear()
	if is_processing():
		_process(0.0)


func _process(delta: float) -> void:
	var p := global_position
	var source := Vector4(p.x, p.y, p.z, 1.0)
	if _origins.is_empty():
		_origins.resize(ROWS)
		_origins.fill(source)
	_partial += delta
	# Keep catch-up bounded even after a long pause.
	for i in mini(ROWS, floori(_partial / STEP)):
		var weight := clampf((_partial - STEP * (i + 1)) / delta, 0.0, 1.0)
		_origins.insert(1, source.lerp(_origins[0], weight))
		_origins.resize(ROWS)
	_partial = fmod(_partial, STEP)
	_origins[0] = source
	_clock += delta
	_mist.set_shader_parameter(&"origins", _origins)
	_mist.set_shader_parameter(&"clock", Vector2(_clock, _partial / STEP))
