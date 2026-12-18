extends CanvasLayer

const SessionState = preload("res://core/session.gd")
var _picker := OptionButton.new()
var _card := PanelContainer.new()
var _bindings: Dictionary[String, Button] = {}
var _list := ScrollContainer.new()
var _waiting := ""
@onready var _comfort := (get_node("/root/Session") as SessionState).comfort
var _buttons: Dictionary[String, CheckBox] = {}
@onready var _graphics := (get_node("/root/Session") as SessionState).graphics


func _ready() -> void:
	layer = 5
	var shade := ColorRect.new()
	add_child(shade)
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	shade.color = Color(0, 0, 0, 0.46)
	shade.add_child(_card)
	_card.theme = Theme.new()
	var paper := StyleBoxFlat.new()
	paper.bg_color = Color("142327")
	paper.border_color = Color("b48a57")
	paper.set_border_width_all(1)
	paper.set_corner_radius_all(12)
	paper.set_content_margin_all(20)
	_card.add_theme_stylebox_override("panel", paper)
	var layout := VBoxContainer.new()
	_card.add_child(layout)
	var heading := HBoxContainer.new()
	layout.add_child(heading)
	var title := Label.new()
	title.text = "Meridian   /   Settings"
	title.modulate = Color("ffda92")
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	heading.add_child(title)
	_list.follow_focus = true
	_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	layout.add_child(_list)
	var column := VBoxContainer.new()
	_list.add_child(column)
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.add_theme_constant_override("separation", 8)
	_section(column, "Graphics")
	column.add_child(_picker)
	for key: String in _graphics.ROWS:
		_picker.add_item(key.capitalize())
	_picker.select(_graphics.ROWS.keys().find(_graphics.preset))
	_picker.allow_reselect = true
	_picker.item_selected.connect(func(index: int) -> void:
		_graphics.select(_picker.get_item_text(index).to_lower())
		_changed())
	for key: String in _graphics.TOGGLES:
		var button := CheckBox.new()
		button.text = _graphics.TOGGLES[key]
		_buttons[key] = button
		column.add_child(button)
		button.toggled.connect(func(on: bool) -> void:
			_graphics.overrides[key] = on
			_changed())
	var sky := OptionButton.new()
	column.add_child(sky)
	for state: StringName in _graphics.WEATHER:
		sky.add_item("Weather: " + String(state).capitalize())
	sky.select(_graphics.WEATHER.find(_graphics.weather))
	sky.item_selected.connect(func(index: int) -> void:
		_graphics.weather = _graphics.WEATHER[index]
		_changed())
	var flashes := CheckBox.new()
	column.add_child(flashes)
	flashes.text = "Reduce flashes"
	flashes.button_pressed = _graphics.reduce_flashes
	flashes.toggled.connect(func(on: bool) -> void:
		_graphics.reduce_flashes = on
		_changed())
	var close := Button.new()
	close.text = "Close (Esc)"
	close.pressed.connect(hide)
	heading.add_child(close)
	_options(column)
	get_viewport().size_changed.connect(_resize)
	_resize()
	visibility_changed.connect(func() -> void:
		_waiting = ""
		_refresh_keys()
		if visible:
			_picker.grab_focus()
			_list.scroll_vertical = 0)
	get_tree().node_added.connect(func(node: Node) -> void:
		if node is WorldEnvironment and node.get_viewport() == get_viewport():
			_apply.call_deferred())
	_apply()


func _apply() -> void:
	_graphics.apply(get_viewport(), get_viewport().find_world_3d().environment)
	for key: String in _buttons:
		_buttons[key].set_pressed_no_signal(_graphics.enabled(key))


func _changed() -> void:
	_apply()
	if _graphics.save() != OK:
		push_error("Could not save graphics settings")


func _resize() -> void:
	var screen := get_viewport().get_visible_rect().size
	var scale := _comfort.number("card_scale") / 100.0
	_card.theme.default_font_size = roundi(16 * scale)
	_card.size = Vector2(480 * scale, 700).min(screen - Vector2.ONE * 32)
	_card.position = (screen - _card.size) / 2


func _section(column: VBoxContainer, text: String) -> void:
	column.add_child(HSeparator.new())
	var label := Label.new()
	label.text = text
	label.modulate = Color("ffda92")
	column.add_child(label)


func _options(column: VBoxContainer) -> void:
	_section(column, "Comfort and sound")
	if AudioServer.get_driver_name() == "Dummy":
		var notice := Label.new()
		notice.text = "No audio device. Sound is off."
		column.add_child(notice)
	for key: String in _comfort.values:
		if key in _comfort.RANGES:
			var slider := HSlider.new()
			var bounds: Array = _comfort.RANGES[key]
			slider.min_value = bounds[0]
			slider.max_value = bounds[1]
			slider.step = bounds[2]
			slider.value = _comfort.values[key]
			var label := Label.new()
			column.add_child(label)
			column.add_child(slider)
			var format := ("FOV" if key == "fov" else key.capitalize()) + "    %d"
			label.text = format % slider.value
			slider.value_changed.connect(func(value: float) -> void:
				label.text = format % value
				_comfort.change(key, int(value))
				if key == "card_scale":
					_resize())
		else:
			var toggle := CheckBox.new()
			toggle.text = "Speak replies to my questions" if key == "speak_replies" else key.capitalize()
			toggle.button_pressed = _comfort.values[key]
			toggle.toggled.connect(func(on: bool) -> void: _comfort.change(key, on))
			column.add_child(toggle)
	_section(column, "Keyboard   /   Select to rebind")
	for key: String in _comfort.keys:
		var button := Button.new()
		_bindings[key] = button
		column.add_child(button)
		button.pressed.connect(func() -> void:
			_waiting = key
			_refresh_keys())
	_refresh_keys()


func _refresh_keys() -> void:
	for action: String in _bindings:
		var code: Key = _comfort.keys[action]
		var label := "Press a key…" if _waiting == action else OS.get_keycode_string(code)
		_bindings[action].text = action.capitalize() + "    /    " + label


func _input(event: InputEvent) -> void:
	if not visible or not event.is_pressed():
		return
	if _waiting and event is InputEventKey and not event.is_echo():
		_comfort.remap(_waiting, (event as InputEventKey).keycode)
		_waiting = ""
		_refresh_keys()
	elif event.is_action_pressed("ui_cancel") or event.is_action_pressed("back_out") or event.is_action_pressed("settings") or event.is_action_pressed("drag"):
		hide()
	else:
		return
	get_viewport().set_input_as_handled()


func _unhandled_input(event: InputEvent) -> void:
	if not visible and event.is_action_pressed("ui_cancel"):
		show()
		get_viewport().set_input_as_handled()
