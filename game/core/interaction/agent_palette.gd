extends CanvasLayer

## Ctrl+Shift+A command palette: search every lead agent on every floor and
## jump straight to its desk. Desktop forwards viewport input before world actions.

signal chosen(key: String)

const Board = preload("res://core/presentation/operations_board.gd")
const Seating = preload("res://core/presentation/seating.gd")
const Floor = preload("res://core/presentation/desk_binder.gd").Floor
const FloorPicker = preload("res://core/arrival/floor_picker.gd")
const UiTheme = preload("res://core/ui/theme.gd")
const Priority = Board.Team.Priority
const WIDTH := 620
const HEAD := 128
const EDGE := 16
const FOOT := 40
const ROW := 58
const GROUP := 34
const MAX_LIST_HEIGHT := 540
const DETAIL_SEPARATOR := " · "
const DETAIL_SIZE := 14

## Section headers are {"title"}; agent rows carry "key".
var rows: Array[Dictionary] = []
var selected := ""
var search := LineEdit.new()
var _agents := {}
var _seating: Seating
var _floors: Array[Floor] = []
var _stale := false
var _needle := ""
var _scroll := 0
var _list_height := ROW
var _shade := ColorRect.new()
var _plate := Control.new()
var _list := Control.new()
var _frame := UiTheme.box(UiTheme.INK, UiTheme.RIM, 0, 2, 18, Color(0, 0, 0, 0.55), UiTheme.CORNER_RADIUS, Vector2(0, 6))
var _entry: Tween


func _init() -> void:
	hide()
	layer = 4
	add_child(_shade)
	UiTheme.apply(_shade, 17)
	_shade.color = Color(0.01, 0.03, 0.05, 0.5)
	_shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_shade.add_child(_plate)
	_plate.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_plate.draw.connect(_draw_plate)
	_plate.add_child(search)
	search.placeholder_text = "Search agents, workspaces or machines"
	search.context_menu_enabled = false
	search.text_changed.connect(func(_text: String) -> void:
		if not search.text.strip_edges().is_empty():
			selected = ""
		_rebuild())
	_plate.add_child(_list)
	_list.clip_contents = true
	_list.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_list.draw.connect(_draw_list)
	_shade.resized.connect(_layout)


func open(agents: Dictionary, seating: Seating, floors: Array[Floor], stale: bool, reduced: bool, preferred := "") -> void:
	search.text = ""
	selected = preferred
	_scroll = 0
	update(agents, seating, floors, stale)
	show()
	if is_inside_tree():
		search.grab_focus()
	if _entry:
		_entry.kill()
	_shade.modulate = Color.WHITE
	offset.y = 0
	if not reduced and is_inside_tree():
		_entry = create_tween().set_parallel().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		_entry.tween_property(_shade, "modulate:a", 1.0, 0.12).from(0.0)
		_entry.tween_property(self, "offset:y", 0.0, 0.16).from(10.0)


func update(agents: Dictionary, seating: Seating, floors: Array[Floor], stale: bool) -> void:
	_agents = agents
	_seating = seating
	_floors = floors
	_stale = stale
	_rebuild(visible)


func close() -> void:
	if search.has_focus():
		search.release_focus()
	hide()


func _row(key: String, agent: Dictionary, place: Vector2i) -> Dictionary:
	var team := Board.Team.new(agent, _seating.helpers(key), _agents)
	var workspace := Board.display_name(agent.get("workspaceLabel"), agent)
	var detail := PackedStringArray()
	if team.total and not _stale:
		detail.append(team.summary())
	var quota := ""
	if not _stale:
		var model := str(agent.get("modelLabel", ""))
		var effort := str(agent.get("effort", ""))
		quota = str(agent.get("quota", ""))
		if model:
			detail.append(model)
		if agent.has("contextPercent"):
			detail.append("%d%% context" % agent.contextPercent)
		if effort:
			detail.append(effort + " effort")
	return {"key":key, "label":Board.agent_label(agent, _stale), "status":team.status,
		"detail":detail, "quota":quota, "workspace":workspace,
		"machine":_floors[place.x - 1].machine, "place":place, "priority":team.priority}


func _rebuild(preserve_scroll := false) -> void:
	var previous_index := _index(selected) if preserve_scroll and _needle == search.text else -1
	_needle = search.text
	var needle := _needle.strip_edges().to_lower()
	var urgent: Array[Dictionary] = []
	var groups: Array[Array] = []
	for i in _floors.size():
		groups.append([])
	for key: String in _agents:
		var agent: Dictionary = _agents[key]
		var place := _seating.location(key) if _seating else Vector2i.ZERO
		# Helpers stay summarized on their lead, like the directory board.
		if key.is_empty() or Board._helper(agent) or place.x < 1 or place.x > _floors.size():
			continue
		var row := _row(key, agent, place)
		if needle and not (needle in str(row.label).to_lower() or needle in str(row.workspace).to_lower()
			or needle in str(row.machine).to_lower()):
			continue
		if row.priority == Priority.INPUT:
			urgent.append(row)
		else:
			groups[place.x - 1].append(row)
	urgent.sort_custom(_by_place)
	rows.clear()
	if urgent:
		rows.append({"title":"NEEDS YOU", "count":urgent.size()})
		rows.append_array(urgent)
	for i in groups.size():
		if groups[i].is_empty():
			continue
		groups[i].sort_custom(_by_workspace)
		var entry := _floors[i]
		var machine := entry.machine + ("  ·  " + entry.part if entry.part else "")
		rows.append({"title":"FLOOR %02d" % (i + 1), "machine":machine})
		rows.append_array(groups[i])
	var selected_index := _index(selected)
	if selected_index < 0:
		var keys := _keys()
		selected = keys[0] if keys else ""
	_layout(selected_index >= 0 and selected_index == previous_index)


static func _by_place(a: Dictionary, b: Dictionary) -> bool:
	return a.place < b.place if a.place != b.place else a.key < b.key


static func _by_workspace(a: Dictionary, b: Dictionary) -> bool:
	var wa := str(a.workspace).to_lower()
	var wb := str(b.workspace).to_lower()
	if wa != wb:
		if wa.is_empty() or wb.is_empty():
			return not wa.is_empty()
		return wa < wb
	return a.priority < b.priority if a.priority != b.priority else _by_place(a, b)


func _keys() -> Array[String]:
	var keys: Array[String] = []
	for row in rows:
		if row.has("key"):
			keys.append(row.key)
	return keys


func _index(key: String) -> int:
	for i in rows.size():
		if rows[i].get("key") == key and not key.is_empty():
			return i
	return -1


func _height(row: Dictionary) -> int:
	return ROW if row.has("key") else GROUP


func _top(index: int) -> int:
	var y := 0
	for i in index:
		y += _height(rows[i])
	return y


func _layout(preserve_scroll := false) -> void:
	var screen := _shade.size
	if screen.x <= 0 or screen.y <= 0:
		return
	var fit := minf(screen.x / 400, screen.y / (HEAD + FOOT + ROW + 32))
	var zoom := minf(fit, clampf(screen.y / 1080, 1, 2))
	_plate.scale = Vector2.ONE * zoom
	var room := screen / zoom - Vector2(24, 32)
	# A fixed list height keeps the search box still while results change.
	_list_height = floori(clampf(room.y - HEAD - FOOT, ROW, MAX_LIST_HEIGHT))
	_plate.size = Vector2(minf(room.x, WIDTH), HEAD + _list_height + FOOT)
	_plate.position = ((screen - _plate.size * zoom) / 2).round()
	search.position = Vector2(EDGE, 74)
	search.size = Vector2(_plate.size.x - EDGE * 2, 40)
	_list.position = Vector2(EDGE, HEAD)
	_list.size = Vector2(_plate.size.x - EDGE * 2, _list_height)
	_reveal(preserve_scroll)


func _reveal(preserve_scroll := false) -> void:
	var index := -1 if preserve_scroll else _index(selected)
	if index >= 0:
		var top := _top(index)
		# Keep a section header in view with its first agent.
		var head := top - GROUP if index > 0 and not rows[index - 1].has("key") else top
		if head < _scroll:
			_scroll = head
		elif top + ROW > _scroll + _list_height:
			_scroll = top + ROW - _list_height
	_scroll = clampi(_scroll, 0, maxi(0, _top(rows.size()) - _list_height))
	_plate.queue_redraw()
	_list.queue_redraw()


# Desktop owns cursor capture and forwards viewport events before world actions.
func handle(event: InputEvent) -> bool:
	if not visible:
		return false
	# LineEdit reports edits deferred; never act on a stale filter.
	if search.text != _needle:
		_rebuild()
	if event.is_action_pressed("ui_cancel") or event.is_action_pressed("back_out") \
		or event.is_action_pressed("agents_menu", false, true):
		close()
	elif event.is_action_pressed("agents_menu", true, true):
		pass
	elif _enter(event):
		_choose(selected)
	elif event is InputEventKey and (event.is_action("ui_down") or event.is_action("ui_up")):
		_navigate(event)
	elif event is InputEventMouse:
		return _mouse(event as InputEventMouse)
	else:
		# Typing edits the search box; nothing else reaches the world.
		return not event is InputEventKey
	return true


# GUI controls edit the search first; never pass leftovers to the world.
func _shortcut_input(_event: InputEvent) -> void:
	if visible:
		get_viewport().set_input_as_handled()


func _enter(event: InputEvent) -> bool:
	var key := event as InputEventKey
	return key and key.pressed and not key.echo and key.keycode in [KEY_ENTER, KEY_KP_ENTER]


func _navigate(event: InputEvent) -> void:
	var step := int(event.is_action_pressed("ui_down", true)) - int(event.is_action_pressed("ui_up", true))
	var keys := _keys()
	if step and keys:
		selected = keys[clampi(keys.find(selected) + step, 0, keys.size() - 1)]
		_reveal()


func _choose(key: String) -> void:
	if key.is_empty():
		return
	close()
	chosen.emit(key)


func _mouse(event: InputEventMouse) -> bool:
	var button := event as InputEventMouseButton
	if button and not button.pressed:
		return true
	if button and button.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
		_scroll += ROW if button.button_index == MOUSE_BUTTON_WHEEL_DOWN else -ROW
		_scroll = clampi(_scroll, 0, maxi(0, _top(rows.size()) - _list_height))
		_list.queue_redraw()
		return true
	var point := _list.get_global_transform_with_canvas().affine_inverse() * event.position
	if not Rect2(Vector2.ZERO, _list.size).has_point(point):
		# Let the search box place its caret.
		var local := search.get_global_transform_with_canvas().affine_inverse() * event.position
		return not Rect2(Vector2.ZERO, search.size).has_point(local)
	var y := point.y + _scroll
	for i in rows.size():
		var top := _top(i)
		if y >= top and y < top + _height(rows[i]):
			if rows[i].has("key"):
				var key: String = rows[i].key
				if event.is_action_pressed("point"):
					_choose(key)
				elif selected != key:
					selected = key
					_list.queue_redraw()
			break
	return true


func _draw_plate() -> void:
	var w := _plate.size.x
	_plate.draw_style_box(_frame, Rect2(Vector2.ZERO, _plate.size))
	_plate.draw_line(Vector2(12, 2), Vector2(w - 12, 2), UiTheme.BRASS)
	_text(_plate, Vector2(EDGE + 4, 32), "M E R I D I A N", 13, UiTheme.BRASS)
	_text(_plate, Vector2(EDGE + 4, 60), "Go to an agent", 24, UiTheme.IVORY)
	_text(_plate, Vector2(w - 106, 32), "AGENTS", 13, UiTheme.BRASS, 76)
	_text(_plate, Vector2(w - 106, 60), "%02d" % _keys().size(), 24, UiTheme.BRASS, 76)
	_text(_plate, Vector2(0, _plate.size.y - 15), "↑ ↓  Select      Enter  Go      Esc  Close", 15, UiTheme.BRASS, int(w))


func _draw_list() -> void:
	var w := _list.size.x
	if rows.is_empty():
		var empty := "No agents match" if search.text.strip_edges() else "No agents yet"
		_text(_list, Vector2(0, 40), empty, 17, UiTheme.MUTED, int(w))
	var y := -_scroll
	for row in rows:
		var h := _height(row)
		if y + h > 0 and y < _list.size.y:
			if row.has("key"):
				_draw_agent(Rect2(0, y, w, h), row)
			else:
				_draw_header(Rect2(0, y, w, h), row)
		y += h
	var total := _top(rows.size())
	if total > _list.size.y:
		var thumb := clampf(_list.size.y * _list.size.y / total, 12.0, _list.size.y)
		var at := (_list.size.y - thumb) * _scroll / float(total - _list.size.y)
		_list.draw_rect(Rect2(w - 3, at, 3, thumb), UiTheme.RIM)


func _draw_header(box: Rect2, row: Dictionary) -> void:
	var title: String = row.title
	var detail := str(row.count) if row.has("count") else str(row.get("machine", ""))
	var at := box.position + Vector2(4, box.size.y - 11)
	_text(_list, at, title, 13, UiTheme.BRASS)
	var indent := ThemeDB.fallback_font.get_string_size(title, HORIZONTAL_ALIGNMENT_LEFT, -1, 13).x + 14
	_text(_list, at + Vector2(indent, 0), FloorPicker.fit_name(detail, box.size.x - indent - 12, 15), 15, UiTheme.IVORY)
	_list.draw_line(box.position + Vector2(0, box.size.y - 2), box.end - Vector2(8, 2), Color("53605b"))


func _draw_agent(box: Rect2, row: Dictionary) -> void:
	var active: bool = row.key == selected
	var pos := box.position
	_list.draw_rect(box.grow_individual(0, -2, -8, -2), Color("294044") if active else Color("17282c"))
	if active:
		_list.draw_rect(Rect2(pos.x, pos.y + 2, 3, box.size.y - 4), UiTheme.BRASS)
	var status: String = row.status
	var ink := UiTheme.BRASS if row.priority == Priority.INPUT or status in ["BLOCKED", "WAITING"] \
		else Board.MINT if status == "WORKING" else UiTheme.MUTED
	_text(_list, pos + Vector2(14, 25), FloorPicker.fit_name(status, 92, 13), 13, ink)
	var place: Vector2i = row.place
	var badge := "ON BREAK" if place.y > Seating.DESKS else "D%02d" % place.y
	if row.priority == Priority.INPUT:
		badge = "F%02d  %s" % [place.x, badge if place.y > Seating.DESKS else FloorPicker.fit_name(str(row.machine), 110, 13)]
	var right := box.size.x - 14 - 8
	var badge_w := ThemeDB.fallback_font.get_string_size(badge, HORIZONTAL_ALIGNMENT_LEFT, -1, 13).x
	_text(_list, pos + Vector2(right - badge_w, 25), badge, 13, UiTheme.BRASS)
	var width := right - badge_w - 12 - 118
	_text(_list, pos + Vector2(118, 25), FloorPicker.fit_name(str(row.label), width, 19), 19, UiTheme.IVORY)
	_text(_list, pos + Vector2(14, 47), _fit_detail(row, right - 14), DETAIL_SIZE, UiTheme.MUTED)


static func _fit_detail(row: Dictionary, width: float) -> String:
	var fields: PackedStringArray = row.detail
	var workspace: String = row.workspace
	var quota := ""
	if row.quota:
		# Use any space the workspace leaves, but give quota at least half the row.
		var available := width if not workspace else maxf(width / 2.0, width - _detail_width(workspace + DETAIL_SEPARATOR))
		quota = FloorPicker.fit_name("Quota: " + str(row.quota), available, DETAIL_SIZE)
	var tail := DETAIL_SEPARATOR + quota if quota else ""
	var detail := FloorPicker.fit_name(workspace, width - _detail_width(tail), DETAIL_SIZE)
	for field in fields:
		var combined := detail + DETAIL_SEPARATOR + field if detail else field
		if _detail_width(combined + tail) <= width:
			detail = combined
	return detail + tail if detail else quota


static func _detail_width(text: String) -> float:
	return ThemeDB.fallback_font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, DETAIL_SIZE).x


func _text(canvas: Control, at: Vector2, text: String, px: int, color: Color, width := -1) -> void:
	var align := HORIZONTAL_ALIGNMENT_CENTER if width > 0 else HORIZONTAL_ALIGNMENT_LEFT
	canvas.draw_string(ThemeDB.fallback_font, at, text, align, width, px, color)
