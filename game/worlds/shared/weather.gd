extends RefCounted

signal lightning

# Cloud cover and precipitation are separate: the pavement stays dry under low cloud.
const LEVELS := {&"clear": Vector2.ZERO, &"overcast": Vector2(0.78, 0),
	&"drizzle": Vector2(0.86, 0.32), &"rain": Vector2.ONE}

var rain := 0.0
var cloud := 0.0
var flash := 0.0
var reduce_flashes := false:
	set(value):
		reduce_flashes = value
		if value:
			flash = 0.0
var _rng := RandomNumberGenerator.new()
var _start := Vector2.ZERO
var _target := Vector2.ZERO
var _duration := 0.0
var _elapsed := 0.0
var _change_in := INF
var _strike_in: float


func _init(session_seed: int) -> void:
	_rng.seed = session_seed
	_strike_in = _rng.randf_range(90, 300)


func set_state(state: StringName, blend_s: float) -> void:
	if state == &"live":
		var index := LEVELS.values().find(_target)
		state = LEVELS.keys()[clampi(index + _rng.randi_range(-1, 1), 0, LEVELS.size() - 1)]
		_change_in = _rng.randf_range(420, 900)
	else:
		_change_in = INF
	_start = Vector2(cloud, rain)
	_target = LEVELS.get(state, Vector2.ZERO)
	_duration = maxf(0, blend_s)
	_elapsed = 0
	advance(0)


func advance(delta: float) -> void:
	_elapsed += delta
	var amount := smoothstep(0, _duration, _elapsed) if _duration > 0 else 1.0
	var levels := _start.lerp(_target, amount)
	cloud = levels.x
	rain = levels.y
	flash = move_toward(flash, 0, delta * 1.8) if rain > 0.9 else 0.0
	if rain > 0.9 and not reduce_flashes:
		_strike_in -= delta
		if _strike_in <= 0:
			_strike_in = _rng.randf_range(90, 300)
			flash = 1.0
			lightning.emit()
	_change_in -= delta
	if _change_in <= 0:
		set_state(&"live", 60)
