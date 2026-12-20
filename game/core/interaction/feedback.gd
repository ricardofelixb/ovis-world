extends Node

const AudioDirector = preload("res://core/audio/audio_director.gd")
const Footsteps = preload("res://core/audio/footsteps.gd")
const Comfort = preload("res://core/settings/comfort.gd")
const UiTheme = preload("res://core/ui/theme.gd")
const CAPTION_MARGIN := 32
const CAPTION_LINES := 4
const RATE := 22050
# Carrier, duration and noise fraction for short, quiet UI cues.
const CUES := {"click": [635, 0.06, 0.18], "hover": [440, 0.045, 0.04]}
var footsteps := Footsteps.new()
var _streams: Dictionary[String, AudioStreamWAV] = {}
var _hover := AudioStreamPlayer.new()
var _click := AudioStreamPlayer.new()
var _caption := Label.new()
var speech_notice := Label.new()
var _speech_fade: Tween
var _reticle := preload("gaze_prompt.gd").new()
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
	add_child(_click)
	_click.bus = &"Foley"
	_click.stream = _streams.click
	_click.volume_db = -16
	add_child(footsteps)
	var layer := CanvasLayer.new()
	add_child(layer)
	layer.add_child(_reticle)
	layer.add_child(_caption)
	var hud := CanvasLayer.new()
	hud.layer = 6 # Above settings and the fullscreen terminal.
	add_child(hud)
	hud.add_child(speech_notice)
	speech_notice.name = "SpeechNotice"
	speech_notice.hide()
	UiTheme.apply(speech_notice)
	var glass := UiTheme.box(UiTheme.GLASS, UiTheme.GLASS_BORDER, 8, 1, 4, UiTheme.SHADOW)
	glass.content_margin_left = 16
	glass.content_margin_right = 16
	speech_notice.add_theme_stylebox_override("normal", glass)
	speech_notice.add_theme_color_override("font_color", UiTheme.BRASS)
	speech_notice.mouse_filter = Control.MOUSE_FILTER_IGNORE
	speech_notice.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	speech_notice.visibility_changed.connect(_reserve_captions)
	_caption.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_caption.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM)
	_caption.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_caption.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_caption.add_theme_constant_override("outline_size", 6)
	_prefs.changed.connect(_reserve_captions)
	_reserve_captions()
	add_child(_hide)
	_hide.one_shot = true
	_hide.timeout.connect(_caption.hide)


func sync_speech(supported: bool, notify := false) -> void:
	if supported and not notify:
		return
	if _speech_fade:
		_speech_fade.kill()
		_speech_fade = null
	if not supported:
		speech_notice.hide()
		return
	speech_notice.text = "Spoken replies on" if _prefs.enabled("speak_replies") else "Spoken replies off"
	speech_notice.modulate.a = 1.0
	speech_notice.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM)
	speech_notice.position.y -= CAPTION_MARGIN
	speech_notice.show()
	_speech_fade = create_tween()
	_speech_fade.tween_interval(1.8)
	if not _prefs.enabled("reduce_motion"):
		_speech_fade.tween_property(speech_notice, "modulate:a", 0.0, 0.2)
	_speech_fade.tween_callback(speech_notice.hide)


# Reserve the whole stack so the prompt never jumps as captions come and go.
func _reserve_captions() -> void:
	var height := _caption.get_theme_font("font").get_height(_prefs.number("caption_size"))
	var spacing := _caption.get_theme_constant("line_spacing")
	var margin := CAPTION_MARGIN + (speech_notice.size.y + 8 if speech_notice.visible else 0.0)
	_caption.position.y = get_viewport().get_visible_rect().size.y - margin - _caption.size.y
	var reserved := margin if speech_notice.visible else 0.0
	if _prefs.enabled("captions"):
		reserved = margin + CAPTION_LINES * (height + spacing)
	_reticle.caption_space = reserved


func caption_space() -> float:
	return _reticle.caption_space


func aim(roaming: bool, action: String) -> void:
	var code: Key = _prefs.keys.interact
	_reticle.aim(roaming, action, code, _prefs.enabled("reduce_motion"))


func play(cue: String) -> void:
	if footsteps.has_surface(cue):
		play_step(cue)
		return
	if _streams.has(cue):
		_click.stream = _streams[cue]
		if AudioDirector.has_output():
			_click.play()


func play_step(surface: String, intensity := Footsteps.WALK_INTENSITY) -> void:
	footsteps.play(surface, intensity)


func hover() -> void:
	if AudioDirector.has_output():
		_hover.play()


func caption(text: String) -> void:
	if _prefs.enabled("captions"):
		var lines := _caption.text.split("\n") if not _hide.is_stopped() else PackedStringArray()
		if not text in lines:
			lines.append(text)
		_caption.text = "\n".join(lines.slice(maxi(0, lines.size() - CAPTION_LINES)))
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
