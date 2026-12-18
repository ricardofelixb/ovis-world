extends CanvasLayer

signal arrived

const Binder = preload("res://core/presentation/desk_binder.gd")
const CLOSE := 0.40
const OPEN := 0.76
const END := 1.20

var _binder: Binder
var _number: int
var _elapsed := 0.0
var _doors := Control.new()


func _init() -> void:
	hide()
	layer = 4
	add_child(_doors)
	_doors.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_doors.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_doors.draw.connect(_draw_doors)


func start(binder: Binder, number: int, reduced: bool) -> void:
	if visible or number == binder.current_floor or number < 1 or number > binder.floors.size():
		return
	_binder = binder
	_number = number
	if reduced:
		_commit()
		return
	_elapsed = 0
	show()
	_doors.queue_redraw()


func advance(delta: float) -> void:
	var previous := _elapsed
	_elapsed += delta
	if previous < CLOSE and _elapsed >= CLOSE:
		# Keep at least one completely opaque frame even after a stall.
		_elapsed = minf(_elapsed, OPEN)
		_commit()
	if _elapsed >= END:
		hide()
	_doors.queue_redraw()


func _commit() -> void:
	_binder.travel(_number)
	if _binder.current_floor == _number:
		arrived.emit()


func _draw_doors() -> void:
	var extent := smoothstep(0, CLOSE, _elapsed) - smoothstep(OPEN, END, _elapsed)
	var size := _doors.size
	var width := ceilf(size.x * 0.5 * extent)
	for x: float in [0.0, size.x - width]:
		_doors.draw_rect(Rect2(x, 0, width, size.y), Color("10292a"))
