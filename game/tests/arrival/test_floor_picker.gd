extends "res://tests/case.gd"

const Picker = preload("res://core/arrival/floor_picker.gd")
const Comfort = preload("res://core/settings/comfort.gd")


func _key(code: Key) -> InputEventKey:
	var key := InputEventKey.new()
	key.keycode = code
	key.pressed = true
	return key


func _button(index: JoyButton) -> InputEventJoypadButton:
	var button := InputEventJoypadButton.new()
	button.button_index = index
	button.pressed = true
	return button


func test_route_only_forwarded_actions_to_a_live_floor_number() -> void:
	var path := "user://lift-%d.cfg" % Time.get_ticks_usec()
	var controls := Comfort.new(path)
	var picker := Picker.new()
	var tree := Engine.get_main_loop() as SceneTree
	tree.root.add_child(picker)
	var trips: Array[int] = []
	picker.chosen.connect(func(number: int) -> void: trips.append(number))
	picker.cancelled.connect(func() -> void: trips.append(0))
	var rooms := PackedStringArray(["Atlas", "Atlas", ""])
	var floors: Array[PackedStringArray] = [rooms, rooms, rooms]
	check(not picker.visible and not picker.handle(_key(KEY_E)), "idle until opened")
	var focus := tree.root.gui_get_focus_owner()
	picker.open(2, floors, true)
	check(picker.visible and tree.root.gui_get_focus_owner() == focus, "no focus transfer")
	check(picker.handle(_key(KEY_DOWN)), "consume navigation before the desktop")
	picker.update_floors(2, [rooms, rooms, PackedStringArray(["New", "", ""])])
	check(controls.remap("interact", KEY_F), "rebind while open")
	picker.handle(_key(KEY_E))
	check(trips.is_empty(), "old binding cannot travel")
	picker.handle(_key(KEY_F))
	check(trips == [3], "keep the selected number when its projects change")
	picker.open(3, floors, true)
	picker.handle(_button(JOY_BUTTON_DPAD_UP))
	picker.handle(_button(JOY_BUTTON_A))
	check(trips == [3, 2], "gamepad chooses relative to the current floor")
	picker.open(3, floors, true)
	picker.update_floors(1, [rooms])
	picker.handle(_key(KEY_ENTER))
	check(trips == [3, 2, 1], "never choose a removed floor")
	picker.open(1, floors, true)
	picker.handle(_key(KEY_ESCAPE))
	picker.open(1, floors, true)
	picker.handle(_button(JOY_BUTTON_B))
	picker.close()
	check(not picker.handle(_key(KEY_ENTER)) and trips == [3, 2, 1, 0, 0], "cancel once, close silently")
	picker.free()
	DirAccess.remove_absolute(path)
	Comfort.new()


func test_one_floor_per_stick_tilt() -> void:
	var picker := Picker.new()
	var tree := Engine.get_main_loop() as SceneTree
	tree.root.add_child(picker)
	var trips: Array[int] = []
	picker.chosen.connect(func(number: int) -> void: trips.append(number))
	var rooms := PackedStringArray(["", "", ""])
	picker.open(1, [rooms, rooms, rooms, rooms], true)
	var stick := InputEventJoypadMotion.new()
	stick.axis = JOY_AXIS_LEFT_Y
	for amount: float in [0.7, 0.9, 1.0, 0.0, 0.8]:
		stick.axis_value = amount
		picker.handle(stick)
	picker.handle(_button(JOY_BUTTON_A))
	check(trips == [3], "two tilts, not four samples")
	picker.free()


func test_mouse_picks_the_displayed_row_after_scroll_and_resize() -> void:
	var view := SubViewport.new()
	view.size = Vector2i(640, 460)
	var tree := Engine.get_main_loop() as SceneTree
	tree.root.add_child(view)
	var picker := Picker.new()
	view.add_child(picker)
	var trips: Array[int] = []
	picker.chosen.connect(func(number: int) -> void: trips.append(number))
	var floors: Array[PackedStringArray] = []
	for number in 40:
		floors.append(PackedStringArray(["North", "South", ""]))
	picker.open(1, floors, true)
	var mouse := InputEventMouseButton.new()
	mouse.position = Vector2(500, 170) # First of three visible rows.
	mouse.pressed = true
	mouse.button_index = MOUSE_BUTTON_WHEEL_DOWN
	picker.handle(mouse)
	mouse.button_index = MOUSE_BUTTON_LEFT
	picker.handle(mouse)
	check(trips == [2], "hit-test the scrolled list, not its original rows")
	picker.open(40, floors, true)
	view.size = Vector2i(360, 260)
	picker.handle(mouse)
	check(trips == [2], "outside the resized plate")
	mouse.position = Vector2(180, 180)
	picker.handle(mouse)
	check(trips == [2, 40], "last floor stays visible in a one-row window")
	view.free()
