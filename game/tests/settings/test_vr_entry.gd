extends "res://tests/case.gd"

const GraphicsCard = preload("res://core/settings/graphics_card.gd")


func test_enter_vr_waits_in_settings_and_can_retry_or_cancel() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var view := SubViewport.new()
	view.size = Vector2i(480, 360)
	tree.root.add_child(view)
	var card := GraphicsCard.new()
	card.hide()
	view.add_child(card)
	card.show()
	var action := card.find_child("EnterVR", true, false) as Button
	var note := card.find_child("VRStatus", true, false) as Label
	var picker := card.find_child("PresetPicker", true, false) as OptionButton
	var world := card.find_child("WorldPicker", true, false) as OptionButton
	var selected := world.selected
	check(action != null and note != null, "Settings offers a VR action and connection status")
	if not action or not note:
		view.free()
		return
	check(not action.is_visible_in_tree() and not note.is_visible_in_tree(), "VR is opt-in")
	var events: Array[String] = []
	card.vr_requested.connect(func() -> void: events.append("request"))
	card.vr_cancelled.connect(func() -> void: events.append("cancel"))
	card.set_vr_available(true)
	await tree.process_frame
	await tree.process_frame
	check(picker.has_focus() and events.is_empty(), "enabling VR keeps desktop focus without starting")
	check(action.is_visible_in_tree() and action.text == "Enter VR", "show Enter VR above Graphics")
	_press(view, KEY_UP)
	check(action.has_focus(), "keyboard reaches Enter VR from the preset")
	_press(view, KEY_ENTER)
	check(events == ["request"] and action.text == "Cancel" and note.text.contains("WiVRn"),
		"start once and explain how to connect while waiting")
	card.set_vr_status("Waiting for a headset. For first use, open WiVRn to pair your headset.", true)
	await tree.process_frame
	await tree.process_frame
	check(action.has_focus() and note.is_visible_in_tree() and note.text.contains("pair"), "show progress in place")
	check(view.get_visible_rect().encloses(note.get_global_rect()) and note.get_line_count() > 1,
		"wrap the status in a small window")
	card.set_vr_status("Connection failed. Open WiVRn.", false)
	check(action.text == "Enter VR" and note.text.contains("failed"), "explain failure and offer another attempt")
	_press(view, JOY_BUTTON_A, true)
	check(events == ["request", "request"], "gamepad retries")
	_press(view, JOY_BUTTON_A, true)
	check(events == ["request", "request", "cancel"] and action.has_focus(), "cancel without leaving Settings")
	_press(view, JOY_BUTTON_DPAD_DOWN, true)
	check(picker.has_focus(), "gamepad returns to Graphics")
	_press(view, JOY_BUTTON_DPAD_UP, true)
	_press(view, JOY_BUTTON_A, true)
	_press(view, KEY_ESCAPE)
	check(not card.visible and events == ["request", "request", "cancel", "request", "cancel"],
		"closing Settings cancels an outstanding request once")
	card.show()
	check(action.text == "Enter VR" and picker.has_focus() and world.selected == selected,
		"reopen on desktop with the same world and no pending request")
	card.hide()
	check(events.size() == 5, "closing idle Settings doesn't cancel again")
	view.free()


func test_double_click_does_not_restart_after_an_immediate_failure() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var view := SubViewport.new()
	view.size = Vector2i(480, 360)
	tree.root.add_child(view)
	var card := GraphicsCard.new()
	card.set_vr_available(true)
	view.add_child(card)
	var attempts: Array[int] = []
	card.vr_requested.connect(func() -> void:
		attempts.append(1)
		card.set_vr_status("WiVRn isn't installed.", false))
	await tree.process_frame
	await tree.process_frame
	var action := card.find_child("EnterVR", true, false) as Button
	for second: bool in [false, true]:
		for down: bool in [true, false]:
			var click := InputEventMouseButton.new()
			click.button_index = MOUSE_BUTTON_LEFT
			click.position = action.get_global_rect().get_center()
			click.pressed = down
			click.double_click = second and down
			view.push_input(click)
	check(attempts.size() == 1, "a double click starts only one connection attempt")
	card.set_vr_available(false)
	var picker := card.find_child("PresetPicker", true, false) as OptionButton
	check(not action.visible and picker.has_focus(), "disabling VR restores preset focus")
	view.free()


func _press(view: Viewport, code: int, pad := false) -> void:
	for down: bool in [true, false]:
		if pad:
			var button := InputEventJoypadButton.new()
			button.button_index = code as JoyButton
			button.pressed = down
			view.push_input(button)
		else:
			var key := InputEventKey.new()
			key.keycode = code as Key
			key.pressed = down
			view.push_input(key)
