extends CanvasLayer

signal covered

const OUT := 0.18
const HOLD := 0.04
const END := 0.46
var _ink := ColorRect.new()
var _elapsed := 0.0


func _init() -> void:
	hide()
	layer = 6 # Above the picker and settings, including their first frame.
	add_child(_ink)
	_ink.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_ink.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_ink.color = Color("070d10")


func start(reduced: bool) -> void:
	if reduced:
		covered.emit()
		return
	_elapsed = 0
	_ink.color.a = 0
	show()


func advance(delta: float) -> void:
	var previous := _elapsed
	_elapsed += delta
	if _elapsed < OUT:
		_ink.color.a = smoothstep(0, OUT, _elapsed)
		return
	if previous < OUT:
		_ink.color.a = 1
		covered.emit()
	_ink.color.a = 1 - smoothstep(OUT + HOLD, END, _elapsed)
	if _elapsed >= END:
		hide()
