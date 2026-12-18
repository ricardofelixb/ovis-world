extends CanvasLayer

signal arrived

const Binder = preload("res://core/presentation/desk_binder.gd")
const SessionState = preload("res://core/session.gd")
const CLOSE := 0.40
const OPEN := 0.76
const END := 1.20

var _binder: Binder
@onready var _session := get_node("/root/Session") as SessionState
var _origin: int
var _number: int
var _owner: String
var _elapsed := 0.0
var _doors := Control.new()
var _foley := preload("res://core/audio/lift_foley.gd").new(CLOSE)


func _init() -> void:
	hide()
	layer = 4
	add_child(_foley)
	visibility_changed.connect(_foley.stop)
	add_child(_doors)
	_doors.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_doors.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_doors.draw.connect(_draw_doors)


func start(binder: Binder, number: int, reduced: bool) -> void:
	if visible or number == binder.current_floor or number < 1 or number > binder.floors.size():
		return
	_binder = binder
	_origin = binder.current_floor
	_number = number
	_owner = binder.seating.floor_machine(number)
	if not _valid():
		return
	if reduced:
		_commit()
		return
	_elapsed = 0
	show()
	_foley.slide(CLOSE)
	_doors.queue_redraw()


func _valid() -> bool:
	var link := _session.link
	return not _binder.stale and not _session.mirror.needs_snapshot \
		and link.state == SessionState.Link.State.READY and link.host_state in ["", "connected"] \
		and _number <= _binder.floors.size() and _binder.seating.floor_machine(_number) == _owner


func advance(delta: float) -> void:
	if not visible:
		return
	if not _valid() or _binder.current_floor != (_origin if _elapsed < CLOSE else _number):
		hide()
		return
	var previous := _elapsed
	_elapsed += delta
	if previous < CLOSE and _elapsed >= CLOSE:
		# Keep at least one completely opaque frame even after a stall.
		_elapsed = minf(_elapsed, OPEN)
		_foley.latch()
		_commit()
	elif _elapsed >= END:
		hide()
	elif previous <= OPEN and _elapsed > OPEN:
		_foley.slide(END - OPEN)
	_doors.queue_redraw()


func _commit() -> void:
	_binder.travel(_number)
	if _binder.current_floor == _number and _valid():
		arrived.emit()
	else:
		hide()


func _draw_doors() -> void:
	var extent := smoothstep(0, CLOSE, _elapsed) - smoothstep(OPEN, END, _elapsed)
	var size := _doors.size
	var width := ceilf(size.x * 0.5 * extent)
	for x: float in [0.0, size.x - width]:
		_doors.draw_rect(Rect2(x, 0, width, size.y), Color("10292a"))
