extends RefCounted

const DAWN := 6.25
const DUSK := 18.75
const FADE_SECONDS := 20.0

var hour: float
var night: bool
var house: float
var exposure: float
var daylight: float
var sun: Vector3
var _fixed := false


func _init() -> void:
	sync()


func sync() -> void:
	if not _fixed:
		var local := Time.get_time_dict_from_system()
		var seconds: float = local.hour * 3600 + local.minute * 60 + local.second
		_sample((seconds + fmod(Time.get_unix_time_from_system(), 1.0)) / 3600.0)


func set_override(value: float) -> void:
	_fixed = true
	_sample(fposmod(value, 24.0))


func _sample(value: float) -> void:
	hour = value
	var noon := absf(hour - (DUSK + DAWN) * 0.5)
	var crossing := maxf(DAWN - hour, hour - DUSK) * 3600.0
	night = crossing >= 0
	house = smoothstep(-FADE_SECONDS / 2, FADE_SECONDS / 2, crossing)
	daylight = 1.0 - smoothstep(4.6, 7.4, noon)
	exposure = lerpf(1.0, 0.86, daylight) * lerpf(0.78, 1.0, smoothstep(0, 6, absf(crossing)))
	var angle := (hour - 12.5) * TAU / 24.0
	sun = Vector3(-sin(angle), cos(angle) * 0.86 + 0.056, -0.52).normalized()
