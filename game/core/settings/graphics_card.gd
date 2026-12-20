extends CanvasLayer

const SessionState = preload("res://core/session.gd")
const UiTheme = preload("res://core/ui/theme.gd")
const Updates = preload("res://core/settings/updates.gd")
var open_url: Callable = func(url: String) -> Error: return OS.shell_open(url)
var request_latest: Callable
var _picker := OptionButton.new()
var _card := PanelContainer.new()
var _bindings: Dictionary[String, Button] = {}
var _list := ScrollContainer.new()
var _waiting := ""
var _update_http: HTTPRequest
var _update_version := Label.new()
var _update_status := Label.new()
var _update_check := Button.new()
var _update_open := Button.new()
var _update_url := Updates.RELEASES_URL
var _checking_updates := false
@onready var _session := get_node("/root/Session") as SessionState
@onready var _comfort := _session.comfort
var _voice_controls := VBoxContainer.new()
var _voice_details := VBoxContainer.new()
var _favorite_rows := VBoxContainer.new()
var _other_rows := VBoxContainer.new()
var _voices_fold := Button.new()
var _other_fold := Button.new()
var _speech_toggle := CheckBox.new()
var _hearts: Dictionary[String, Button] = {}
var _previews: Dictionary[String, Button] = {}
var _preview := preload("voice_preview.gd").new()
var _buttons: Dictionary[String, CheckBox] = {}
@onready var _graphics := (get_node("/root/Session") as SessionState).graphics


func _ready() -> void:
	layer = 5
	var shade := ColorRect.new()
	add_child(shade)
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	shade.color = Color(0, 0, 0, 0.46)
	shade.add_child(_card)
	UiTheme.apply(_card, 16)
	_card.add_theme_stylebox_override("panel", UiTheme.box(UiTheme.SURFACE, UiTheme.RIM, 20))
	var layout := VBoxContainer.new()
	_card.add_child(layout)
	var heading := HBoxContainer.new()
	layout.add_child(heading)
	var title := Label.new()
	title.text = "Meridian   /   Settings"
	title.modulate = UiTheme.BRASS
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
	_updates(column)
	get_viewport().size_changed.connect(_resize)
	_resize()
	visibility_changed.connect(func() -> void:
		_waiting = ""
		_refresh_keys()
		if visible:
			_picker.grab_focus()
			_list.scroll_vertical = 0
		else:
			_voices_fold.button_pressed = false
			_other_fold.button_pressed = false
			_preview.cancel())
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
	label.modulate = UiTheme.BRASS
	column.add_child(label)


func _options(column: VBoxContainer) -> void:
	_section(column, "Comfort and sound")
	if AudioServer.get_driver_name() == "Dummy":
		var notice := Label.new()
		notice.text = "No audio device. Sound is off."
		column.add_child(notice)
	for key: String in _comfort.values:
		if key in ["voice", "speak_replies"]:
			continue
		if key in _comfort.RANGES:
			_slider(column, key)
		else:
			var toggle := CheckBox.new()
			toggle.text = key.capitalize()
			toggle.button_pressed = _comfort.values[key]
			toggle.toggled.connect(func(on: bool) -> void: _comfort.change(key, on))
			column.add_child(toggle)
	_voices(column)
	_section(column, "Keyboard   /   Select to rebind")
	for key: String in _comfort.keys:
		var button := Button.new()
		_bindings[key] = button
		column.add_child(button)
		button.pressed.connect(func() -> void:
			_waiting = key
			_refresh_keys())
	_refresh_keys()


func _slider(column: VBoxContainer, key: String) -> void:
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


func _voices(column: VBoxContainer) -> void:
	column.add_child(_voice_controls)
	_voice_controls.add_child(HSeparator.new())
	_voices_fold.name = "VoicesDisclosure"
	_other_fold.name = "OtherVoicesDisclosure"
	_disclosure(_voice_controls, _voices_fold, _voice_details, "Voices")
	_speech_toggle.text = "Spoken replies   /   Ctrl+Shift+S"
	_speech_toggle.toggled.connect(func(on: bool) -> void: _comfort.change("speak_replies", on))
	_voice_details.add_child(_speech_toggle)
	_slider(_voice_details, "voice")
	_voice_details.add_child(_favorite_rows)
	_disclosure(_voice_details, _other_fold, _other_rows, "Other voices")
	for voice: String in _comfort.VOICES:
		var row := HBoxContainer.new()
		var group := _favorite_rows if voice in _comfort.favorites else _other_rows
		group.add_child(row)
		var name_label := Label.new()
		name_label.text = voice.capitalize()
		name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(name_label)
		var heart := Button.new()
		heart.toggle_mode = true
		heart.custom_minimum_size.x = 40
		heart.tooltip_text = "Favorite " + name_label.text
		row.add_child(heart)
		_hearts[voice] = heart
		heart.toggled.connect(func(on: bool) -> void: _comfort.favorite(voice, on))
		var preview := Button.new()
		preview.tooltip_text = "Preview " + name_label.text
		preview.custom_minimum_size.x = 100
		row.add_child(preview)
		_previews[voice] = preview
		preview.pressed.connect(func() -> void: _preview.toggle(voice))
	add_child(_preview)
	_preview.setup(_session.link)
	_preview.changed.connect(_refresh_voices)
	_comfort.changed.connect(_refresh_voices)
	_session.mirror.changed.connect(_refresh_voice_support)
	_session.link.state_changed.connect(_refresh_voice_support)
	_session.link.received.connect(func(frame: Dictionary) -> void:
		if frame.type == "link.state":
			_refresh_voice_support())
	_session.input_focus_changed.connect(func(active: bool) -> void:
		if not active:
			_preview.cancel())
	_refresh_voice_support()
	_refresh_voices()


func _disclosure(parent: VBoxContainer, button: Button, details: VBoxContainer, label: String) -> void:
	button.toggle_mode = true
	button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	button.text = "▸  " + label
	parent.add_child(button)
	details.hide()
	parent.add_child(details)
	button.toggled.connect(func(open: bool) -> void:
		button.text = ("▾  " if open else "▸  ") + label
		details.visible = open
		if open:
			_reveal_voice_details.call_deferred(details)
		_refresh_voices())


func _reveal_voice_details(details: VBoxContainer) -> void:
	if details.is_visible_in_tree() and details.get_child_count() > 0:
		_list.ensure_control_visible(details.get_child(0) as Control)


func _refresh_voice_support() -> void:
	_voice_controls.visible = _session.speech_supported()
	if not _voice_controls.visible:
		_preview.cancel(false)
		_voices_fold.button_pressed = false
		_other_fold.button_pressed = false


func _refresh_voices() -> void:
	if _preview.voice and (not _voices_fold.button_pressed or \
		not _other_fold.button_pressed and _preview.voice not in _comfort.favorites):
		_preview.cancel()
	_speech_toggle.set_pressed_no_signal(_comfort.enabled("speak_replies"))
	for voice: String in _hearts:
		var favored := voice in _comfort.favorites
		var row := _hearts[voice].get_parent() as Control
		var group := _favorite_rows if favored else _other_rows
		if row.get_parent() != group:
			var focus := row.get_viewport().gui_get_focus_owner()
			row.reparent(group, false)
			if focus and row.is_ancestor_of(focus):
				if row.is_visible_in_tree():
					focus.grab_focus()
				else:
					_other_fold.grab_focus()
		_hearts[voice].set_pressed_no_signal(favored)
		_hearts[voice].text = "♥" if favored else "♡"
		_hearts[voice].disabled = favored and _comfort.favorites.size() == 1
		_previews[voice].text = "Stop" if _preview.voice == voice else ("Unavailable" if _preview.unavailable == voice else "Play")
	_other_fold.visible = _other_rows.get_child_count() > 0


func _updates(column: VBoxContainer) -> void:
	_section(column, "Updates")
	_update_version.text = "Version " + Updates.VERSION
	column.add_child(_update_version)
	_update_status.visible = false
	_update_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(_update_status)
	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation", 8)
	column.add_child(actions)
	_update_check.text = "Check for updates"
	_update_check.pressed.connect(_start_update_check)
	actions.add_child(_update_check)
	_update_open.text = "Open release page"
	_update_open.visible = false
	_update_open.pressed.connect(func() -> void: open_url.call(_update_url))
	actions.add_child(_update_open)


func _start_update_check() -> void:
	if _checking_updates:
		return
	_checking_updates = true
	_update_check.disabled = true
	_update_check.text = "Checking…"
	_update_status.visible = true
	_update_status.modulate = Color.WHITE
	_update_status.text = "Checking GitHub Releases…"
	if request_latest.is_valid():
		request_latest.call(Callable(self, "_on_update_checked"))
		return
	if _update_http == null:
		_update_http = HTTPRequest.new()
		_update_http.timeout = Updates.TIMEOUT_SECONDS
		_update_http.use_threads = true
		_update_http.body_size_limit = Updates.MAX_BODY_BYTES
		_update_http.max_redirects = 3
		_update_http.request_completed.connect(_on_http_completed)
		add_child(_update_http)
	var err := _update_http.request(Updates.LATEST_API_URL, Updates.request_headers())
	if err != OK:
		_on_update_checked(HTTPRequest.RESULT_CANT_CONNECT, 0, PackedByteArray())


func _on_http_completed(result: int, response_code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	_on_update_checked(result, response_code, body)


func _on_update_checked(result: int, response_code: int, body: PackedByteArray) -> void:
	_checking_updates = false
	_update_check.disabled = false
	var outcome := Updates.parse_latest_response(result, response_code, body)
	var status: String = outcome.get("status", "error")
	var message: String = outcome.get("message", "Could not check for updates")
	var url: String = outcome.get("url", Updates.RELEASES_URL)
	_update_url = url
	_update_status.visible = true
	_update_status.text = message
	if status == "available":
		_update_status.modulate = UiTheme.BRASS
		_update_check.text = "Check again"
		_update_open.visible = true
	else:
		_update_status.modulate = Color.WHITE
		_update_check.text = "Check for updates"
		_update_open.visible = false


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
	elif event.is_action_pressed("ui_cancel") or event.is_action_pressed("back_out") or event.is_action_pressed("settings"):
		hide()
	else:
		return
	get_viewport().set_input_as_handled()


func _unhandled_input(event: InputEvent) -> void:
	if not visible and event.is_action_pressed("ui_cancel"):
		show()
		get_viewport().set_input_as_handled()
