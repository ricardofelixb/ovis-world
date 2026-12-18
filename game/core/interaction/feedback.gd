extends Node

const Comfort = preload("res://core/settings/comfort.gd")
const RATE := 22050
# Carrier, duration and noise fraction for short, quiet foley.
const CUES := {"oak": [118, 0.17, 0.26], "travertine": [260, 0.12, 0.48],
	"rug": [74, 0.22, 0.65], "click": [635, 0.06, 0.18], "lift": [330, 1.4, 0], "rain": [0, 2, 1]}
var _streams: Dictionary[String, AudioStreamWAV] = {}
var _rain := AudioStreamPlayer.new()
var _player := AudioStreamPlayer.new()
var _caption := Label.new()
var _hide := Timer.new()
var _prefs: Comfort


func setup(prefs: Comfort) -> void:
	_prefs = prefs
	for cue: String in CUES:
		var params: Array = CUES[cue]
		var hz: float = params[0]
		var duration: float = params[1]
		var noise: float = params[2]
		_streams[cue] = _sound(hz, duration, noise)
	add_child(_rain)
	add_child(_player)
	_rain.bus = &"Ambience"
	_rain.stream = _streams.rain
	_rain.volume_db = -28
	_rain.play()
	_player.volume_db = -16
	var layer := CanvasLayer.new()
	add_child(layer)
	layer.add_child(_caption)
	_caption.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_caption.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM)
	_caption.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_caption.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_caption.position.y -= 32
	_caption.add_theme_constant_override("outline_size", 6)
	add_child(_hide)
	_hide.one_shot = true
	_hide.timeout.connect(_caption.hide)


func play(cue: String) -> void:
	_player.stream = _streams[cue]
	_player.play()
	if cue == "lift":
		_rain.stop()
		caption("[Lift chime]")


func caption(text: String) -> void:
	if _prefs.enabled("captions"):
		_caption.text = text
		_caption.add_theme_font_size_override("font_size", _prefs.number("caption_size"))
		_caption.show()
		_hide.start(1.4)


static func _sound(hz: float, duration: float, noise: float) -> AudioStreamWAV:
	var stream := AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = RATE
	var rng := RandomNumberGenerator.new()
	rng.seed = 41
	var bytes := PackedByteArray()
	bytes.resize(2 * roundi(RATE * duration))
	var hiss := 0.0
	for i in roundi(RATE * duration):
		var t := float(i) / RATE
		var phase := TAU * hz * t
		hiss = lerpf(hiss, rng.randf_range(-1, 1), 0.32)
		var tone := 0.7 * sin(phase) + 0.25 * sin(phase * 2.01)
		var envelope := smoothstep(0, 0.005, t) * exp(-6 * t / duration)
		bytes.encode_s16(i * 2, roundi(30000 * envelope * lerpf(tone, hiss, noise)))
	stream.data = bytes
	return stream
