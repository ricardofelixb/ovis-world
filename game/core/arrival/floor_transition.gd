extends CanvasLayer

signal arrived

const Picker = preload("floor_picker.gd")
const Feedback = preload("res://core/interaction/feedback.gd")
const Binder = preload("res://core/presentation/desk_binder.gd")
const SessionState = preload("res://core/session.gd")
const UiTheme = preload("res://core/ui/theme.gd")
const CLOSE := 0.40
const OPEN := 0.76
const END := 1.20

var _binder: Binder
@onready var _session := get_node("/root/Session") as SessionState
var _origin: int
var _direction: int
var _number: int
var _owner: String
var _elapsed := 0.0
var _doors := ColorRect.new()
var _metal := ShaderMaterial.new()
var _dial := Control.new()
var _radius := 1.0
var _foley := preload("res://core/audio/lift_foley.gd").new(CLOSE)


func _init() -> void:
	hide()
	layer = 0 # Above the room, below Feedback's accessibility captions.
	add_child(_foley)
	visibility_changed.connect(_foley.stop)
	add_child(_doors)
	_doors.mouse_behavior_recursive = Control.MOUSE_BEHAVIOR_DISABLED
	_doors.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_metal.shader = preload("lift_doors.gdshader")
	_doors.material = _metal
	_doors.add_child(_dial)
	_dial.draw.connect(_draw_dial)
	_doors.resized.connect(_layout)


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
	_direction = -1 if _number > _origin else 1
	_elapsed = 0
	show()
	_foley.slide(CLOSE)
	_layout()
	_animate()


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
	_animate()


func _commit() -> void:
	_binder.travel(_number)
	if _binder.current_floor == _number and _valid():
		arrived.emit()
	else:
		hide()


func _layout() -> void:
	if not visible:
		return
	# Reserve the stack up front so the chime caption can't move a latched dial.
	var screen := _doors.size
	var bottom := screen.y
	for sibling in get_parent().get_children():
		var feedback := sibling as Feedback
		if feedback:
			bottom = maxf(128, screen.y - feedback.caption_space())
			break
	var side := minf(screen.x, screen.y)
	_radius = minf(minf(side, bottom) * .45, maxf(110, side * .18))
	var center_y := minf(screen.y * .5, bottom - _radius - 6)
	_dial.size = Vector2.ONE * _radius * 2
	_dial.position = (Vector2(screen.x * .5, center_y) - _dial.size * .5).round()
	_metal.set_shader_parameter("radius", _radius)
	_metal.set_shader_parameter("dial_y", center_y)


func _animate() -> void:
	# Quintic close: both velocity and acceleration settle to zero at the latch.
	var t := minf(_elapsed / CLOSE, 1.0)
	var closed := t * t * t * (10.0 + t * (6.0 * t - 15.0))
	# Ease out of the lock more slowly than we came in.
	var release := clampf((_elapsed - OPEN) / (END - OPEN), 0.0, 1.0)
	closed -= smoothstep(0, 1, release * lerpf(.6, 1, release))
	var hold := smoothstep(CLOSE, OPEN, _elapsed)
	_metal.set_shader_parameter("closed", closed)
	_metal.set_shader_parameter("latch", smoothstep(CLOSE - .05, CLOSE, _elapsed) - hold)
	_metal.set_shader_parameter("glint_y", _direction * hold * .62)
	# The two halves share lettering only within the last few pixels of travel.
	_dial.modulate.a = 1.0 - smoothstep(0, 4, (1.0 - closed) * _doors.size.x)
	if _dial.modulate.a > 0:
		_dial.queue_redraw()


func _draw_dial() -> void:
	if not visible or _number > _binder.floors.size():
		return
	var r := _radius
	var center := (_dial.size / 2).round()
	var brass := UiTheme.BRASS
	# Cut index marks and a backlit chevron, like the directory's brass buttons.
	for side: int in [-1, 1]:
		for tick in range(-3, 4):
			var unit := Vector2.RIGHT.rotated(tick * PI / 18) * side
			var start := .73 if tick == 0 else .79
			_dial.draw_line(center + unit * r * start, center + unit * r * .87, UiTheme.RIM, r * .01, true)
	var point := center + Vector2.UP * r * .55
	var rise := Vector2.DOWN * _direction * r * .06
	var wing := Vector2.RIGHT * r * .14
	var arrow := PackedVector2Array([point - rise - wing, point + rise, point - rise + wing])
	_dial.draw_polyline(arrow, brass, r * .04, true)
	var px := roundi(r * .157)
	var machine := Picker.fit_name(_binder.floors[_number - 1].machine, r * 1.26, px)
	_text(center + Vector2.DOWN * r * .205, "%02d" % _number, roundi(r * (.73 if _number < 100 else .55)), brass)
	_text(center + Vector2.DOWN * r * .50, machine, px, UiTheme.IVORY)


func _text(at: Vector2, text: String, px: int, ink: Color) -> void:
	var font := ThemeDB.fallback_font
	var width := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, px).x
	var origin := (at - Vector2.RIGHT * width / 2).round()
	_dial.draw_string(font, origin + Vector2.DOWN * 2, text, HORIZONTAL_ALIGNMENT_LEFT, -1, px, Color.BLACK)
	_dial.draw_string(font, origin, text, HORIZONTAL_ALIGNMENT_LEFT, -1, px, ink)
