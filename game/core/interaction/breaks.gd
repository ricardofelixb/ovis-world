extends CanvasLayer

signal requested(key: String, destination: int, visit: bool)
signal unavailable(message: String)
signal hire_requested(identity: Array)

const SessionState = preload("res://core/session.gd")
const Binder = preload("res://core/presentation/desk_binder.gd")
const Board = preload("res://core/presentation/operations_board.gd")
const Ui = preload("res://core/ui/theme.gd")
const DESKS := Binder.Seating.DESKS

var binder: Binder
var _scroll := ScrollContainer.new()
var _list := VBoxContainer.new()
var _title := Label.new()
var _actions: Array[Callable] = []
var _index := 0


func _init() -> void:
	hide()
	layer = 5
	var shade := ColorRect.new()
	shade.color = Ui.SCRIM
	add_child(shade)
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var center := CenterContainer.new()
	shade.add_child(center)
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var panel := PanelContainer.new()
	Ui.apply(panel, 17)
	panel.add_theme_stylebox_override("panel", Ui.box(Ui.INK, Ui.RIM, 20))
	center.add_child(panel)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 14)
	panel.add_child(column)
	_title.modulate = Ui.BRASS
	column.add_child(_title)
	column.add_child(_scroll)
	_scroll.follow_focus = true
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.add_child(_list)
	var hint := Label.new()
	hint.text = "↑ ↓  Choose     Enter  Select     Esc  Cancel"
	hint.modulate = Ui.MUTED
	column.add_child(hint)


func _option(label: String, action: Callable) -> void:
	var button := Button.new()
	button.text = label
	button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	button.custom_minimum_size = Vector2(360, 37)
	button.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	button.add_theme_stylebox_override("normal", Ui.box(Ui.SURFACE, Ui.RIM, 8))
	button.add_theme_stylebox_override("focus", Ui.box(Color("294044"), Ui.IVORY, 8))
	_actions.append(action)
	button.pressed.connect(_choose.bind(_actions.size() - 1))
	_list.add_child(button)


func _show_options(title: String) -> void:
	_scroll.custom_minimum_size = Vector2(382, minf(_actions.size() * 43, get_viewport().get_visible_rect().size.y * 0.65))
	_title.text = title
	_index = 0
	show()
	(_list.get_child(0) as Button).grab_focus()


func close() -> void:
	hide()
	_actions.clear()
	for child in _list.get_children():
		_list.remove_child(child)
		child.queue_free()


func _choose(index: int) -> void:
	var action := _actions[index]
	close()
	action.call()


func handle(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel") or event.is_action_pressed("back_out"):
		close()
	elif event.is_action_pressed("ui_accept"):
		_choose(_index)
	elif event.is_action_pressed("ui_down", true) or event.is_action_pressed("ui_up", true):
		_index = posmod(_index + (1 if event.is_action_pressed("ui_down", true) else -1), _actions.size())
		(_list.get_child(_index) as Button).grab_focus()


func _name(key: String) -> String:
	var session := get_node("/root/Session") as SessionState
	var agent: Dictionary = session.mirror.agents.get(key, {})
	return Board.agent_label(agent)


func vacancy(identity: Array) -> void:
	var number: int = identity[1]
	for station in binder.stations:
		if binder.seating.can_return(station.key, number):
			_option("Call back   ·   " + _name(station.key), _confirm.bind(station.key, number,
				binder.identity(station.key), [], true))
	if _actions.is_empty():
		hire_requested.emit(identity)
		return
	_option("Hire new", hire_requested.emit.bind(identity))
	_show_options("Desk %02d" % number)


func toggle(key: String, visit := true) -> void:
	var place := binder.seating.location(key)
	if place.x != binder.current_floor or binder.identity(key).is_empty() or key != binder.seating.lead_for(key):
		return
	binder.prepare_lounge()
	var recall := place.y > DESKS
	var start := 1 if recall else DESKS + 1
	var end := DESKS if recall else binder.stations.size()
	var best := 0
	var distance := INF
	var origin := binder.stations[place.y - 1].desk.global_position
	for n in range(start, end + 1):
		var station := binder.stations[n - 1]
		if station.key or (recall and not binder.seating.can_return(key, n)):
			continue
		var gap := origin.distance_squared_to(station.desk.global_position)
		if recall and n == binder.seating.home(key):
			gap = -1
		if gap < distance:
			best = n
			distance = gap
	if best:
		requested.emit(key, best, visit)
	elif recall:
		_swap(key, visit)
	else:
		unavailable.emit("All lounge seats are taken")


func _swap(key: String, visit: bool) -> void:
	for n in range(1, DESKS + 1):
		var other := binder.stations[n - 1].key
		if other and binder.seating.can_return(key, n):
			_option("Desk %02d   ·   %s" % [n, _name(other)], _confirm.bind(key, n,
				binder.identity(key), binder.identity(other), visit))
	if _actions.is_empty():
		unavailable.emit("No desk for this workspace. Press E to use the laptop.")
	else:
		_show_options("Swap seats with " + _name(key))


func _confirm(key: String, number: int, original: Array, other: Array, visit: bool) -> void:
	var occupant := binder.seating.occupant(binder.current_floor, number)
	if original.is_empty() or binder.identity(key) != original or binder.identity(occupant) != other:
		unavailable.emit("Seats changed. Choose again.")
		return
	requested.emit(key, number, visit)
