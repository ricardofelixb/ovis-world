extends CanvasLayer

signal vr_requested()
signal vr_cancelled()

const SessionState = preload("res://core/session.gd")
const Board = preload("res://core/presentation/operations_board.gd")
const UiTheme = preload("res://core/ui/theme.gd")
const Updates = preload("res://core/settings/updates.gd")
const WorldContract = preload("res://core/world_contract.gd")
const VOICE_ERRORS := {
	"network": "Couldn't download the voices. Check your internet connection.",
	"checksum": "The download was damaged.",
	"disk-full": "This PC doesn't have enough free disk space.",
	"failed": "Something went wrong while installing the voices.",
}
const DOUBLE_CLICK_MS := 500
var open_url: Callable = func(url: String) -> Error: return OS.shell_open(url)
var refresh_rate: Callable = _screen_refresh_rate
var request_latest: Callable
var discover_worlds: Callable
var _vr_action := Button.new()
var _vr_status := Label.new()
var _vr_busy := false
var _picker := OptionButton.new()
var _world_section := VBoxContainer.new()
var _world_picker := OptionButton.new()
var _worlds: Array[Dictionary] = []
var _scale_label := Label.new()
var _scale_slider := HSlider.new()
var _scale_dragging := false
var _fps_slider := HSlider.new()
var _fps_label := Label.new()
var _fps_dragging := false
var _fps_ceiling := 0
var _desktop_max_fps := 0
var _card := PanelContainer.new()
var _title := Label.new()
var _bindings: Dictionary[String, Button] = {}
var _groups: Array[Button] = []
var _broadcast := Label.new()
var _previous := Label.new()
var _dictate := Label.new()
var _dictation_toggle := CheckBox.new()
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
var _voice_details := VBoxContainer.new()
var _voice_note := Label.new()
var _voice_progress := ProgressBar.new()
var _voice_action := Button.new()
var _voice_library := VBoxContainer.new()
var _voice_remove := Button.new()
var _voice_remove_note := Label.new()
var _voice_confirm := HBoxContainer.new()
var _voice_keep := Button.new()
var _voice_delete := Button.new()
var _voice_state := ""
var _voice_pressed := -DOUBLE_CLICK_MS
var _favorite_rows := VBoxContainer.new()
var _other_rows := VBoxContainer.new()
var _voices_fold := Button.new()
var _other_fold := Button.new()
var _hearts: Dictionary[String, Button] = {}
var _previews: Dictionary[String, Button] = {}
var _preview := preload("voice_preview.gd").new()
var _machine_controls := VBoxContainer.new()
var _machine_details := VBoxContainer.new()
var _machine_rows := VBoxContainer.new()
var _machines_fold := Button.new()
var _machine_toggles: Dictionary[String, CheckBox] = {}
var _buttons: Dictionary[String, CheckBox] = {}
@onready var _graphics := (get_node("/root/Session") as SessionState).graphics


func _init() -> void:
	_vr_action.hide()
	set_vr_status("", false)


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
	_title.text = "Ovis World   /   Settings"
	_title.modulate = UiTheme.BRASS
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	heading.add_child(_title)
	_refresh_world_title()
	_list.follow_focus = true
	_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	layout.add_child(_list)
	var column := VBoxContainer.new()
	_list.add_child(column)
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.add_theme_constant_override("separation", 8)
	_vr_action.name = "EnterVR"
	_vr_action.pressed.connect(_on_vr_pressed)
	# The second click would cancel or retry an immediate failure.
	_vr_action.gui_input.connect(func(event: InputEvent) -> void:
		var click := event as InputEventMouseButton
		if click and click.double_click:
			_vr_action.accept_event())
	column.add_child(_vr_action)
	_vr_status.name = "VRStatus"
	_vr_status.modulate = UiTheme.TEXT_SOFT
	_vr_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(_vr_status)
	_section(column, "Graphics")
	_picker.name = "PresetPicker"
	column.add_child(_picker)
	for key: String in _graphics.ROWS:
		_picker.add_item(key.capitalize())
	_picker.select(_graphics.ROWS.keys().find(_graphics.preset))
	_picker.allow_reselect = true
	_picker.item_selected.connect(func(index: int) -> void:
		_graphics.select(_picker.get_item_text(index).to_lower())
		_changed())
	_scale_label.name = "RenderScaleLabel"
	column.add_child(_scale_label)
	_scale_slider.name = "RenderScaleSlider"
	_scale_slider.min_value = _graphics.RENDER_SCALE_RANGE[0]
	_scale_slider.max_value = _graphics.RENDER_SCALE_RANGE[1]
	_scale_slider.step = _graphics.RENDER_SCALE_RANGE[2]
	column.add_child(_scale_slider)
	# Resizing the 3D buffers on every drag step drops frames, so a drag applies on release.
	_scale_slider.drag_started.connect(func() -> void: _scale_dragging = true)
	_scale_slider.drag_ended.connect(func(_moved: bool) -> void: _apply_scale())
	_scale_slider.value_changed.connect(func(value: float) -> void:
		_scale_label.text = _scale_text(int(value))
		if not _scale_dragging:
			_apply_scale())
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
	var blur_label := Label.new()
	blur_label.name = "MotionBlurLabel"
	column.add_child(blur_label)
	var blur_slider := HSlider.new()
	blur_slider.name = "MotionBlurSlider"
	blur_slider.min_value = _graphics.MOTION_BLUR_RANGE[0]
	blur_slider.max_value = _graphics.MOTION_BLUR_RANGE[1]
	blur_slider.step = _graphics.MOTION_BLUR_RANGE[2]
	blur_slider.value = _graphics.motion_blur
	column.add_child(blur_slider)
	blur_label.text = _motion_blur_label(_graphics.motion_blur)
	blur_slider.value_changed.connect(func(value: float) -> void:
		_graphics.set_motion_blur(int(value))
		blur_label.text = _motion_blur_label(_graphics.motion_blur)
		_changed())
	_add_fps_limit(column)
	var close := Button.new()
	close.text = "Close (Esc)"
	close.pressed.connect(hide)
	heading.add_child(close)
	_world(column)
	_options(column)
	_updates(column)
	get_viewport().size_changed.connect(_resize)
	_resize()
	visibility_changed.connect(func() -> void:
		_waiting = ""
		_refresh_keys()
		if visible:
			_sync_fps_limit()
			_refresh_world_title()
			_sync_world_selection()
			_refresh_dictation()
			_refresh_machines()
			_picker.grab_focus()
			_list.scroll_vertical = 0
		else:
			_cancel_vr()
			# Godot skips drag_ended if the last input event was already handled.
			if _fps_dragging:
				_apply_fps_limit()
			if _scale_dragging:
				_apply_scale()
			for group in _groups:
				group.button_pressed = false
			_voices_fold.button_pressed = false
			_other_fold.button_pressed = false
			_machines_fold.button_pressed = false
			_ask_remove(false)
			_preview.cancel())
	get_tree().node_added.connect(_on_node_added)
	_apply()


func _exit_tree() -> void:
	var tree := get_tree()
	if tree and tree.node_added.is_connected(_on_node_added):
		tree.node_added.disconnect(_on_node_added)
	var viewport := get_viewport()
	if viewport and viewport.size_changed.is_connected(_resize):
		viewport.size_changed.disconnect(_resize)
	if _comfort:
		if _comfort.changed.is_connected(_refresh_voices):
			_comfort.changed.disconnect(_refresh_voices)
		if _comfort.changed.is_connected(_refresh_dictation):
			_comfort.changed.disconnect(_refresh_dictation)
		if _comfort.changed.is_connected(_refresh_machines):
			_comfort.changed.disconnect(_refresh_machines)
	if _session:
		if _session.mirror.changed.is_connected(_refresh_dictation):
			_session.mirror.changed.disconnect(_refresh_dictation)
		if _session.mirror.changed.is_connected(_refresh_machines):
			_session.mirror.changed.disconnect(_refresh_machines)
		if _session.link.state_changed.is_connected(_refresh_dictation):
			_session.link.state_changed.disconnect(_refresh_dictation)
		if _session.link.state_changed.is_connected(_refresh_voice_setup):
			_session.link.state_changed.disconnect(_refresh_voice_setup)
		if _session.link.state_changed.is_connected(_refresh_machines):
			_session.link.state_changed.disconnect(_refresh_machines)
		if _session.link.received.is_connected(_on_link_received):
			_session.link.received.disconnect(_on_link_received)
		if _session.input_focus_changed.is_connected(_on_input_focus_changed):
			_session.input_focus_changed.disconnect(_on_input_focus_changed)


func _on_node_added(node: Node) -> void:
	if is_inside_tree() and node is WorldEnvironment and node.get_viewport() == get_viewport():
		_apply.call_deferred()


func set_vr_available(available: bool) -> void:
	if not available:
		_cancel_vr()
		if _vr_action.has_focus():
			_picker.grab_focus()
	_vr_action.visible = available
	_vr_status.visible = available and not _vr_status.text.is_empty()


func set_vr_status(message: String, busy: bool) -> void:
	_vr_busy = busy
	_vr_action.text = "Cancel" if busy else "Enter VR"
	_vr_status.text = message
	_vr_status.visible = _vr_action.visible and not message.is_empty()


func _on_vr_pressed() -> void:
	if not _vr_action.is_visible_in_tree():
		return
	if _vr_busy:
		_cancel_vr()
		return
	set_vr_status("Waiting for your headset. Connect in WiVRn and pair there if prompted.", true)
	vr_requested.emit()


func _cancel_vr() -> void:
	if _vr_busy:
		set_vr_status("", false)
		vr_cancelled.emit()


func set_world_name(world_name: String) -> void:
	_title.text = "%s   /   Settings" % (world_name if not world_name.is_empty() else "Ovis World")
	_sync_world_selection()


func _world_loader() -> Node:
	var parent := get_parent()
	var loader := parent.get_node_or_null("WorldLoader") if parent else null
	if not loader and parent and parent.get("world") is Node3D:
		loader = parent
	return loader


func _current_world_id(loader: Node) -> StringName:
	if loader:
		var loaded_id: Variant = loader.get("current_world_id")
		if loaded_id is StringName:
			var id_name: StringName = loaded_id
			if not id_name.is_empty():
				return id_name
		var current: Variant = loader.get("world")
		if current is Node3D:
			var world: Node3D = current
			var profile_id := WorldContract.profile_of(world).id
			if not profile_id.is_empty():
				return profile_id
	return StringName(_comfort.world) if _comfort else WorldContract.DEFAULT_WORLD


func _refresh_world_title() -> void:
	var loader := _world_loader()
	var current: Variant = loader.get("world") if loader else null
	if current is Node3D:
		var world: Node3D = current
		set_world_name(WorldContract.profile_of(world).display_name)


func _world(column: VBoxContainer) -> void:
	column.add_child(_world_section)
	_section(_world_section, "World")
	_world_picker.name = "WorldPicker"
	_world_picker.allow_reselect = true
	_world_section.add_child(_world_picker)
	_world_picker.item_selected.connect(_on_world_selected)
	_refresh_worlds()


func _refresh_worlds() -> void:
	var source := discover_worlds if discover_worlds.is_valid() else WorldContract.discover_worlds
	var raw: Variant = source.call()
	_worlds.clear()
	if raw is Array:
		var entries: Array = raw
		for entry: Variant in entries:
			if entry is Dictionary:
				var info: Dictionary = entry
				if info.has("id"):
					_worlds.append(info)
	_world_picker.clear()
	for entry: Dictionary in _worlds:
		var id := StringName(str(entry["id"]))
		var label := str(entry.get("name", ""))
		_world_picker.add_item(label if not label.is_empty() else String(id).capitalize())
	_world_section.visible = not _worlds.is_empty()
	_sync_world_selection()


func _sync_world_selection() -> void:
	if _worlds.is_empty():
		return
	var active := _current_world_id(_world_loader())
	var target_index := 0
	for i in _worlds.size():
		if StringName(str(_worlds[i]["id"])) == active:
			target_index = i
			break
	if _world_picker.selected != target_index:
		_world_picker.select(target_index)


func _on_world_selected(index: int) -> void:
	if index < 0 or index >= _worlds.size():
		return
	var target_id := StringName(str(_worlds[index]["id"]))
	var loader := _world_loader()
	if loader and loader.has_method(&"is_switching") and loader.call(&"is_switching") == true:
		_sync_world_selection()
		return
	var current_id := _current_world_id(loader)
	if not loader:
		_comfort.set_world(String(target_id))
		return
	if target_id == current_id:
		_comfort.set_world(String(target_id))
		return
	loader.call(&"switch_to", target_id)
	var accepted: bool = (loader.has_method(&"is_switching") and loader.call(&"is_switching") == true) \
		or _current_world_id(loader) == target_id
	if accepted:
		_comfort.set_world(String(target_id))
		hide()
	else:
		_sync_world_selection()


func _screen_refresh_rate() -> float:
	# Native Wayland reports screen 0 for every window. Keep all connected rates selectable.
	if DisplayServer.get_name() == "Wayland":
		var fastest := -1.0
		for screen in DisplayServer.get_screen_count():
			fastest = maxf(fastest, DisplayServer.screen_get_refresh_rate(screen))
		return fastest
	return DisplayServer.screen_get_refresh_rate(get_window().current_screen)


func _add_fps_limit(column: VBoxContainer) -> void:
	_fps_label.name = "FPSLimitLabel"
	column.add_child(_fps_label)
	_fps_slider.name = "FPSLimitSlider"
	_fps_slider.min_value = _graphics.MIN_FPS
	_fps_slider.step = 1
	column.add_child(_fps_slider)
	_sync_fps_limit()
	_fps_slider.drag_started.connect(func() -> void: _fps_dragging = true)
	_fps_slider.drag_ended.connect(func(_moved: bool) -> void: _apply_fps_limit())
	_fps_slider.value_changed.connect(func(_value: float) -> void:
		_show_fps_limit()
		if not _fps_dragging:
			_apply_fps_limit())
	# A window can move to another display without resizing.
	var timer := Timer.new()
	add_child(timer)
	timer.timeout.connect(func() -> void:
		if visible or _graphics.fps_limit:
			_sync_fps_limit())
	timer.start(1.0)


func refresh_vr_fps() -> void:
	# A handoff can change the frame budget without changing displays.
	_fps_ceiling = 0
	_fps_dragging = false
	_sync_fps_limit()


func _sync_fps_limit() -> void:
	if _graphics.get(&"stereo") == true:
		if _fps_slider.editable:
			_desktop_max_fps = Engine.max_fps
			_fps_slider.editable = false
		_fps_label.text = "FPS limit    Managed by headset"
		Engine.max_fps = 0
		return
	if not _fps_slider.editable:
		_fps_slider.editable = true
		Engine.max_fps = _desktop_max_fps
	if _fps_dragging:
		return
	var hz: float = refresh_rate.call()
	var ceiling := maxi(_graphics.MIN_FPS, roundi(hz)) if hz > 0 else 60
	if _fps_ceiling == ceiling:
		return
	_fps_ceiling = ceiling
	var limit := mini(_graphics.fps_limit, ceiling)
	# Shrinking the range can emit value_changed. Keep the saved preference intact.
	_fps_slider.set_block_signals(true)
	_fps_slider.max_value = ceiling + 1
	_fps_slider.set_value_no_signal(limit if limit else ceiling + 1)
	_fps_slider.set_block_signals(false)
	_show_fps_limit()
	# Leave an explicit --max-fps alone when no in-game limit was requested.
	if limit:
		Engine.max_fps = limit


func _selected_fps() -> int:
	return 0 if _fps_slider.value == _fps_slider.max_value else int(_fps_slider.value)


func _show_fps_limit() -> void:
	var limit := _selected_fps()
	_fps_label.text = "FPS limit    " + (str(limit) if limit else "Unlimited")


func _apply_fps_limit() -> void:
	_fps_dragging = false
	if _graphics.get(&"stereo") == true:
		_sync_fps_limit()
		return
	var limit := _selected_fps()
	if limit == mini(_graphics.fps_limit, _fps_ceiling):
		return
	_graphics.fps_limit = limit
	Engine.max_fps = limit
	_save()


static func _motion_blur_label(value: int) -> String:
	return "Motion blur    Off" if value == 0 else "Motion blur    %d%%" % value


static func _scale_text(value: int) -> String:
	return "Render resolution    %d%%" % value


func _show_scale() -> void:
	_scale_slider.set_value_no_signal(_graphics.render_scale)
	_scale_label.text = _scale_text(_graphics.render_scale)


# Skips the full apply, which would restart Meridian's reflection warm-up.
func _apply_scale() -> void:
	_scale_dragging = false
	if int(_scale_slider.value) == _graphics.render_scale:
		return
	_graphics.set_render_scale(int(_scale_slider.value))
	_graphics.scale_view(get_viewport(), _graphics.render_scale)
	_save()


func _apply() -> void:
	_graphics.apply(get_viewport(), get_viewport().find_world_3d().environment)
	for key: String in _buttons:
		_buttons[key].set_pressed_no_signal(_graphics.enabled(key))
	_show_scale()


func _changed() -> void:
	_apply()
	_save()


func _save() -> void:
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
		if key in ["voice", "toggle_push_to_talk"]:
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
	_machines(column)
	_controls(column)
	_refresh_dictation()
	_refresh_machines()


func _controls(column: VBoxContainer) -> void:
	_section(column, "Controls")
	var roam := _group(column, "Roaming")
	_binding(roam, "interact", "Quick travel · pick up a card")
	_binding(roam, "activate", "Walk to target")
	_binding(roam, "talk", "Talk · tap again to send")
	_fixed(roam, "Broadcast to room / floor", "", _broadcast)
	_binding(roam, "replay", "Replay last reply")
	_binding(roam, "all_notes", "Browse all notes")
	_binding(roam, "dismiss", "Dismiss agent")
	_binding(roam, "next_target", "Next agent")
	_fixed(roam, "Previous agent", "", _previous)
	_fixed(roam, "Jump to next agent", "Ctrl+Tab")
	_fixed(roam, "Jump to previous agent", "Ctrl+Shift+Tab")
	_fixed(roam, "Sprint", "Shift")
	_fixed(roam, "Settings / Cancel", "Esc")
	for action: String in ["forward", "back", "left", "right", "look_left", "look_right", "look_up", "look_down"]:
		_binding(roam, action, action.capitalize())
	var office := _group(column, "Office")
	_fixed(office, "Search agents", _chord("agents_menu"))
	_fixed(office, "Floors", _chord("floors_menu"))
	_fixed(office, "Overview", _chord("overview_menu"))
	_fixed(office, "Workspace notes", _chord("notes_menu"))
	_fixed(office, "Pull requests", _chord("prs_board"))
	_fixed(office, "Next alert", _chord("next_alert"))
	_fixed(office, "Previous visited agent", _chord("jump_back"))
	_fixed(office, "Next visited agent", _chord("jump_forward"))
	var desk := _group(column, "Desk")
	_fixed(desk, "Dictate", _chord("push_to_talk"), _dictate)
	_dictation_toggle.text = "Tap instead of hold to dictate"
	_dictation_toggle.button_pressed = _comfort.enabled("toggle_push_to_talk")
	_dictation_toggle.toggled.connect(func(on: bool) -> void: _comfort.change("toggle_push_to_talk", on))
	desk.add_child(_dictation_toggle)
	_fixed(desk, "Fullscreen", "F11")
	_fixed(desk, "Fit fullscreen", "Ctrl+0")
	_fixed(desk, "Zoom", "Ctrl+Wheel")
	_fixed(desk, "Copy", _chord("terminal_copy"))
	_fixed(desk, "Paste", _chord("terminal_paste"))
	_fixed(desk, "New line", "Shift+Enter")
	_fixed(desk, "Send Escape to terminal", "Esc")
	_fixed(desk, "Stand up", _chord("stand_up"))
	_refresh_keys()


func _group(column: VBoxContainer, title: String) -> VBoxContainer:
	var fold := Button.new()
	fold.name = title + "Disclosure"
	_groups.append(fold)
	var rows := VBoxContainer.new()
	_disclosure(column, fold, rows, title)
	return rows


func _chord(action: String) -> String:
	var code: Key = _comfort.CHORDS[action]
	return "Ctrl+Shift+" + OS.get_keycode_string(code)


func _row(parent: VBoxContainer, title: String, shortcut: Control) -> void:
	var row := HBoxContainer.new()
	parent.add_child(row)
	var label := Label.new()
	label.text = title
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	row.add_child(label)
	row.add_child(shortcut)


func _binding(parent: VBoxContainer, action: String, title: String) -> void:
	var button := Button.new()
	button.custom_minimum_size.x = 96
	button.tooltip_text = "Change shortcut"
	_bindings[action] = button
	_row(parent, title, button)
	button.pressed.connect(func() -> void:
		_waiting = action
		_refresh_keys())


func _fixed(parent: VBoxContainer, title: String, text: String, shortcut := Label.new()) -> void:
	shortcut.name = title.replace("/", "").to_pascal_case()
	shortcut.text = text
	shortcut.modulate = UiTheme.BRASS
	_row(parent, title, shortcut)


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
	column.add_child(HSeparator.new())
	_voices_fold.name = "VoicesDisclosure"
	_other_fold.name = "OtherVoicesDisclosure"
	_disclosure(column, _voices_fold, _voice_details, "Voices")
	_voice_progress.show_percentage = false
	_voice_progress.custom_minimum_size.y = 10
	for control: Control in [_voice_note, _voice_progress, _voice_action, _voice_library]:
		_voice_details.add_child(control)
	_slider(_voice_library, "voice")
	_voice_library.add_child(_favorite_rows)
	_disclosure(_voice_library, _other_fold, _other_rows, "Other voices")
	for control: Control in [_voice_remove_note, _voice_remove, _voice_confirm]:
		_voice_library.add_child(control)
	for label: Label in [_voice_note, _voice_remove_note]:
		label.modulate = UiTheme.TEXT_SOFT
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_voice_remove.text = "Remove voices"
	_voice_keep.text = "Keep voices"
	_voice_delete.text = "Delete"
	for button: Button in [_voice_keep, _voice_delete]:
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_voice_confirm.add_child(button)
	_voice_action.pressed.connect(func() -> void:
		if _voice_click():
			var request := "cancel" if _voice_state == "installing" else "install"
			_session.link.send({"v":1, "type":"voices." + request}))
	_voice_remove.pressed.connect(func() -> void:
		if _voice_click():
			_ask_remove(true))
	_voice_keep.pressed.connect(_ask_remove.bind(false))
	_voice_delete.pressed.connect(func() -> void:
		if _voice_click():
			_preview.cancel()
			_voice_remove_note.text = "Removing…"
			_voice_keep.disabled = true
			_voice_delete.disabled = true
			_session.link.send({"v":1, "type":"voices.remove"}))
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
	_comfort.changed.connect(_refresh_dictation)
	_session.mirror.changed.connect(_refresh_dictation)
	_session.link.state_changed.connect(_refresh_dictation)
	_session.link.state_changed.connect(_refresh_voice_setup)
	_session.link.received.connect(_on_link_received)
	_session.input_focus_changed.connect(_on_input_focus_changed)
	_refresh_voices()
	_refresh_voice_setup()


func _on_link_received(frame: Dictionary) -> void:
	if frame.type == "link.state":
		_refresh_dictation()
		_refresh_machines()
	elif frame.type == "voices.status":
		_refresh_voice_setup()


func _on_input_focus_changed(active: bool) -> void:
	if not active:
		_preview.cancel()


# The second click of a double click lands on whatever replaced the first button.
func _voice_click() -> bool:
	var now := Time.get_ticks_msec()
	if now - _voice_pressed < DOUBLE_CLICK_MS:
		return false
	_voice_pressed = now
	return true


func _ask_remove(ask: bool) -> void:
	var focus := get_viewport().gui_get_focus_owner()
	_voice_confirm.visible = ask
	_voice_remove.visible = not ask
	_voice_remove_note.visible = ask
	_voice_remove_note.text = "Delete the voices from this PC? You can download them again."
	_voice_keep.disabled = false
	_voice_delete.disabled = false
	if focus and not focus.is_visible_in_tree() and _voice_library.is_visible_in_tree():
		(_voice_keep if ask else _voice_remove).grab_focus()


func _refresh_voice_setup() -> void:
	if not is_inside_tree():
		return
	var status := _session.link.voices
	var state: String = status.get("state", "")
	var error: String = status.get("error", "")
	var received: int = status.get("received", 0)
	var total: int = status.get("total", 0)
	var size := "%d MB" % roundi(total / 1e6)
	var finished := _voice_state == "installing" and state == "installed"
	var focus := get_viewport().gui_get_focus_owner()
	_voice_state = state
	_ask_remove(false)
	_voice_library.visible = state == "installed"
	_voice_note.visible = state != "installed"
	_voice_progress.visible = state == "installing"
	_voice_progress.max_value = maxi(total, 1)
	_voice_progress.value = received
	_voice_action.visible = state in ["absent", "installing"]
	match state:
		"absent":
			_voice_note.text = VOICE_ERRORS.get(error, "Voices run on this PC. What they read never leaves it.")
			_voice_action.text = "Try again" if error in VOICE_ERRORS else "Turn on voices · %s download" % size
		"installing":
			_voice_note.text = "Downloading %d of %s. You can close Settings." % [roundi(received / 1e6), size]
			_voice_action.text = "Cancel"
		"installed":
			if error == "remove-failed":
				_voice_remove_note.text = "Couldn't delete the voices. Try again."
				_voice_remove_note.show()
		"unsupported": _voice_note.text = "This PC can't run the voices."
		_: _voice_note.text = "Connecting" if _session.link.state == SessionState.Link.State.READY else _session.link.status()
	if state != "installed":
		_preview.cancel(false)
		_other_fold.button_pressed = false
	var favorite: String = _comfort.favorites[0]
	if focus and _voice_details.is_ancestor_of(focus) and not get_viewport().gui_get_focus_owner() and _voice_details.is_visible_in_tree():
		(_voice_action if _voice_action.visible else _previews[favorite] if state == "installed" else _voices_fold).grab_focus()
	if finished and _voice_details.is_visible_in_tree():
		_preview.toggle(favorite)


func _machines(column: VBoxContainer) -> void:
	column.add_child(_machine_controls)
	_machine_controls.add_child(HSeparator.new())
	_machines_fold.name = "MachinesDisclosure"
	_disclosure(_machine_controls, _machines_fold, _machine_details, "Machines")
	var hint := Label.new()
	hint.text = "Uncheck a machine to hide its floors, search and alerts."
	hint.modulate = UiTheme.TEXT_SOFT
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_machine_details.add_child(hint)
	_machine_details.add_child(_machine_rows)
	_comfort.changed.connect(_refresh_machines)
	_session.mirror.changed.connect(_refresh_machines)
	_session.link.state_changed.connect(_refresh_machines)
	_refresh_machines()


func _machines_label() -> String:
	var hidden := 0
	for id: String in _machine_toggles:
		if _comfort.is_machine_hidden(id):
			hidden += 1
	return "Machines · %d hidden" % hidden if hidden > 0 else "Machines"


func _update_machines_fold() -> void:
	_machines_fold.text = ("▾  " if _machines_fold.button_pressed else "▸  ") + _machines_label()


func _refresh_machines() -> void:
	if not visible:
		return
	var known := {}
	for id: Variant in _session.mirror.machines:
		if not id is String or str(id).strip_edges().is_empty():
			continue
		var machine_id: String = id
		var raw: Variant = _session.mirror.machines[machine_id]
		if not raw is Dictionary:
			continue
		var source: Dictionary = raw
		if source.get("state", "connected") == "connected" or _comfort.is_machine_hidden(machine_id):
			known[machine_id] = true
	for agent: Dictionary in _session.mirror.agents.values():
		var owner: Variant = agent.get("machineId")
		if owner is String and not str(owner).strip_edges().is_empty() and agent.get("freshness", "live") == "live":
			known[owner] = true
	var names: Dictionary[String, String] = {}
	for id: String in known:
		var source: Dictionary = _session.mirror.machines.get(id, {})
		names[id] = Board.display_name(source.get("name"), {"machineId": id})
	for agent: Dictionary in _session.mirror.agents.values():
		var owner: Variant = agent.get("machineId")
		if owner is String and names.has(owner):
			names[owner] = Board.display_name(names[owner], agent)
	var ids: Array[String] = []
	for id: String in known:
		ids.append(id)
	ids.sort_custom(func(a: String, b: String) -> bool:
		var la := (names[a] if not names[a].is_empty() else "Machine").to_lower()
		var lb := (names[b] if not names[b].is_empty() else "Machine").to_lower()
		return la < lb if la != lb else a < b)
	var focus := get_viewport().gui_get_focus_owner() if get_viewport() else null
	for id: String in _machine_toggles.keys():
		if not known.has(id):
			var stale_toggle := _machine_toggles[id]
			if focus and stale_toggle == focus:
				_machines_fold.grab_focus()
			_machine_toggles.erase(id)
			_machine_rows.remove_child(stale_toggle)
			stale_toggle.queue_free()
	for index in ids.size():
		var id := ids[index]
		var label := names[id] if not names[id].is_empty() else "Machine"
		var toggle: CheckBox = _machine_toggles.get(id)
		if toggle == null:
			toggle = CheckBox.new()
			toggle.clip_text = true
			toggle.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
			toggle.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			_machine_rows.add_child(toggle)
			_machine_toggles[id] = toggle
			toggle.toggled.connect(func(show_machine: bool) -> void:
				_comfort.set_machine_hidden(id, not show_machine))
		toggle.text = label
		toggle.set_pressed_no_signal(not _comfort.is_machine_hidden(id))
		if toggle.get_index() != index:
			_machine_rows.move_child(toggle, index)
	_machine_controls.visible = not ids.is_empty()
	if ids.is_empty():
		_machines_fold.button_pressed = false
	_update_machines_fold()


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
			_reveal_details.call_deferred(button, details)
		if button in _groups:
			_waiting = ""
			_refresh_keys()
		elif button == _machines_fold:
			_update_machines_fold()
		else:
			_refresh_voices())


func _reveal_details(button: Button, details: VBoxContainer) -> void:
	# Wait for nested rows to settle before scrolling the group into view.
	await get_tree().process_frame
	if not details.is_visible_in_tree():
		return
	var viewport := _list.get_global_rect()
	var top := button.global_position.y
	if top < viewport.position.y or details.get_global_rect().end.y > viewport.end.y:
		_list.scroll_vertical += roundi(top - viewport.position.y)


func _refresh_dictation() -> void:
	if not visible:
		return
	var dictate := false
	if _session.has_live_snapshot():
		var machines := _session.visible_machines()
		for agent: Dictionary in _session.visible_agents().values():
			var caps: Dictionary = agent.get("capabilities", {})
			if agent.get("freshness") != "live":
				continue
			var machine: Dictionary = machines.get(agent.get("machineId"), {})
			if machine.get("freshness") != "live":
				continue
			if caps.get("dictate"):
				dictate = true
				break
	_dictate.get_parent_control().visible = dictate
	_dictation_toggle.visible = dictate


func _refresh_voices() -> void:
	if _preview.voice and (not _voices_fold.button_pressed or \
		not _other_fold.button_pressed and _preview.voice not in _comfort.favorites):
		_preview.cancel()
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
		_bindings[action].text = "Press a key…" if _waiting == action else _comfort.key_label(action)
	_broadcast.text = "Alt+" + _comfort.key_label("talk")
	_previous.text = "Shift+" + _comfort.key_label("next_target")


func _input(event: InputEvent) -> void:
	if not visible or not event.is_pressed():
		return
	if _waiting and event is InputEventKey and not event.is_echo():
		var key := event as InputEventKey
		if not key.get_modifiers_mask():
			_comfort.remap(_waiting, key.keycode)
		_waiting = ""
		_refresh_keys()
	elif event is InputEventJoypadButton and _vr_action.has_focus() and event.is_action_pressed("activate"):
		_on_vr_pressed()
	elif event.is_action_pressed("ui_cancel") or event.is_action_pressed("back_out") or event.is_action_pressed("settings"):
		hide()
	else:
		return
	get_viewport().set_input_as_handled()


func _unhandled_input(event: InputEvent) -> void:
	if not visible and event.is_action_pressed("ui_cancel"):
		show()
		get_viewport().set_input_as_handled()
