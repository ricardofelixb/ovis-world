extends Node

const AudioDirector = preload("res://core/audio/audio_director.gd")
const Comfort = preload("res://core/settings/comfort.gd")
const RATE := 22050
# Carrier, duration and noise fraction for short, quiet foley.
const CUES := {"oak": [118, 0.17, 0.26], "travertine": [260, 0.12, 0.48],
	"rug": [74, 0.22, 0.65], "click": [635, 0.06, 0.18], "hover": [440, 0.045, 0.04]}
var _streams: Dictionary[String, AudioStreamWAV] = {}
var _hover := AudioStreamPlayer.new()
var _player := AudioStreamPlayer.new()
var _caption := Label.new()
var _reticle := Control.new()
var _action := Label.new()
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
	add_child(_hover)
	_hover.bus = &"Foley"
	_hover.stream = _streams.hover
	_hover.volume_db = -30
	add_child(_player)
	_player.bus = &"Foley"
	_player.volume_db = -16
	var layer := CanvasLayer.new()
	add_child(layer)
	layer.add_child(_reticle)
	_reticle.name = "Reticle"
	_reticle.hide()
	_reticle.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_reticle.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	_reticle.draw.connect(func() -> void:
		_reticle.draw_circle(Vector2.ZERO, 3.5, Color("101b20aa"), true, -1, true)
		_reticle.draw_circle(Vector2.ZERO, 2, Color("fff0cc"), true, -1, true))
	_reticle.add_child(_action)
	_action.name = "Action"
	_action.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_action.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_action.position.y = 14
	_action.modulate = Color("fff0cc")
	_action.add_theme_constant_override("outline_size", 5)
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


func aim(roaming: bool, action: String) -> void:
	_reticle.visible = roaming
	_action.visible = not action.is_empty()
	if _action.visible:
		var code: Key = _prefs.keys.interact
		_action.text = OS.get_keycode_string(code) + " · " + action


func play(cue: String) -> void:
	_player.stream = _streams[cue]
	if AudioDirector.has_output():
		_player.play()


func hover() -> void:
	if AudioDirector.has_output():
		_hover.play()


func caption(text: String) -> void:
	if _prefs.enabled("captions"):
		var lines := _caption.text.split("\n") if not _hide.is_stopped() else PackedStringArray()
		if not text in lines:
			lines.append(text)
		_caption.text = "\n".join(lines.slice(maxi(0, lines.size() - 4)))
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
