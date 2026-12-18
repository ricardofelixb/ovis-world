extends CanvasLayer

const SessionState = preload("res://core/session.gd")
var _picker := OptionButton.new()
var _buttons: Dictionary[String, CheckBox] = {}
@onready var _graphics := (get_node("/root/Session") as SessionState).graphics


func _ready() -> void:
	var panel := PanelContainer.new()
	add_child(panel)
	panel.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	panel.grow_vertical = Control.GROW_DIRECTION_BOTH
	var column := VBoxContainer.new()
	panel.add_child(column)
	column.custom_minimum_size.x = 260
	var title := Label.new()
	title.text = "Graphics"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	column.add_child(title)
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
	column.add_child(close)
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


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel"):
		visible = not visible
		if visible:
			_picker.grab_focus()
		get_viewport().set_input_as_handled()
