extends Node

const AudioDirector = preload("res://core/audio/audio_director.gd")
const Footsteps = preload("res://core/audio/footsteps.gd")
const Comfort = preload("res://core/settings/comfort.gd")
const TerminalView = preload("res://core/terminal/terminal_view.gd")
const CAPTION_MARGIN := 32
const CAPTION_LINES := 4
const RATE := 22050
# Carrier, duration and noise fraction for short, quiet UI cues.
const CUES := {"click": [635, 0.06, 0.18], "hover": [440, 0.045, 0.04]}
static var _mono: Font
var footsteps := Footsteps.new()
var _streams: Dictionary[String, AudioStreamWAV] = {}
var _hover := AudioStreamPlayer.new()
var _click := AudioStreamPlayer.new()
var _caption := Label.new()
var _corner := Label.new()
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
	layer.add_child(_corner)
	_corner.name = "CornerHint"
	_corner.hide()
	_corner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_corner.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_corner.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_corner.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	_corner.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT)
	_corner.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_corner.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_corner.add_theme_font_override("font", _mono_font())
	_corner.add_theme_color_override("font_color", Color("d8e1e8c8"))
	_corner.add_theme_color_override("font_outline_color", Color("0b1218cc"))
	_corner.add_theme_constant_override("outline_size", 3)
	get_viewport().size_changed.connect(_layout_corner)
	_layout_corner()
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


# Reserve the whole stack so the prompt never jumps as captions come and go.
func _reserve_captions() -> void:
	var height := _caption.get_theme_font("font").get_height(_prefs.number("caption_size"))
	var spacing := _caption.get_theme_constant("line_spacing")
	_caption.position.y = get_viewport().get_visible_rect().size.y - CAPTION_MARGIN - _caption.size.y
	_reticle.caption_space = CAPTION_MARGIN + CAPTION_LINES * (height + spacing) if _prefs.enabled("captions") else 0


func caption_space() -> float:
	return _reticle.caption_space


func aim(roaming: bool, action: String) -> void:
	var code: Key = _prefs.keys.interact
	_reticle.aim(roaming, action, code, _prefs.enabled("reduce_motion"))


func corner_hint(visible_hint: bool) -> void:
	if not visible_hint:
		_corner.hide()
		return
	var code: Key = _prefs.keys.interact
	var next := "[%s] to enter" % OS.get_keycode_string(code)
	if _corner.text != next:
		_corner.text = next
	if not _corner.visible:
		_corner.show()


func _layout_corner() -> void:
	if not is_inside_tree():
		return
	var view := get_viewport().get_visible_rect().size
	var unit := clampf(minf(view.x / 1536.0, view.y / 864.0), 0.9, 2.5)
	_corner.add_theme_font_size_override("font_size", roundi(12 * unit))
	_corner.offset_right = -roundf(20 * unit)
	_corner.offset_bottom = -roundf(16 * unit)


static func _mono_font() -> Font:
	if _mono:
		return _mono
	var loaded: FontFile = null
	if not OS.has_feature("editor"):
		loaded = load(TerminalView.FONT_PATH) as FontFile
	else:
		loaded = FontFile.new()
		if loaded.load_dynamic_font(TerminalView.FONT_PATH) != OK:
			loaded = null
	_mono = loaded if loaded else ThemeDB.fallback_font
	return _mono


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
