extends "res://tests/case.gd"

const Picker = preload("res://core/arrival/floor_picker.gd")
const Comfort = preload("res://core/settings/comfort.gd")

var tree := Engine.get_main_loop() as SceneTree
var entry := Picker.Floor.new("Orchard", PackedStringArray(["Atlas", "Atlas", ""]))
var floors: Array[Picker.Floor] = [entry, entry, entry]
var trips: Array[int] = []


func _mount(view: Viewport) -> Picker:
	var picker := Picker.new()
	view.add_child(picker)
	picker.chosen.connect(func(number: int) -> void: trips.append(number))
	picker.cancelled.connect(func() -> void: trips.append(0))
	return picker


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


func test_cancel_only_when_forwarded_and_open() -> void:
	var picker := _mount(tree.root)
	check(not picker.visible and not picker.handle(_key(KEY_E)), "idle until opened")
	var focus := tree.root.gui_get_focus_owner()
	picker.open(2, floors, true)
	check(picker.visible and tree.root.gui_get_focus_owner() == focus, "no focus transfer")
	tree.root.push_input(_key(KEY_ESCAPE))
	check(picker.visible and trips.is_empty(), "Desktop decides whether to forward input")
	picker.handle(_key(KEY_ESCAPE))
	picker.open(1, floors, true)
	picker.handle(_button(JOY_BUTTON_B))
	picker.close()
	check(not picker.handle(_key(KEY_ENTER)) and trips == [0, 0], "cancel once, close silently")
	picker.free()


func test_rebound_interact_chooses_by_number_after_project_change() -> void:
	var path := "user://lift-%d.cfg" % Time.get_ticks_usec()
	var controls := Comfort.new(path)
	var picker := _mount(tree.root)
	picker.open(2, floors, true)
	check(picker.handle(_key(KEY_DOWN)), "consume navigation before the desktop")
	picker.update_floors(2, [entry, entry, Picker.Floor.new("Studio", PackedStringArray(["New", "", ""]))])
	check(controls.remap("interact", KEY_F), "rebind while open")
	picker.handle(_key(KEY_E))
	check(trips.is_empty(), "old binding cannot travel")
	picker.handle(_key(KEY_F))
	check(trips == [3], "keep the selected number when its projects change")
	picker.free()
	DirAccess.remove_absolute(path)
	Comfort.new()


func test_start_at_current_and_clamp_when_floors_disappear() -> void:
	var picker := _mount(tree.root)
	picker.open(3, floors, true)
	picker.handle(_button(JOY_BUTTON_DPAD_UP))
	picker.handle(_button(JOY_BUTTON_A))
	check(trips == [2], "gamepad chooses relative to the current floor")
	picker.open(3, floors, true)
	picker.update_floors(1, [entry])
	picker.handle(_key(KEY_ENTER))
	check(trips == [2, 1], "never choose a removed floor")
	picker.free()


func test_one_floor_per_stick_tilt() -> void:
	var picker := _mount(tree.root)
	picker.open(1, [entry, entry, entry, entry], true)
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
	tree.root.add_child(view)
	var picker := _mount(view)
	floors.resize(40)
	floors.fill(entry)
	picker.open(1, floors, true)
	var mouse := InputEventMouseButton.new()
	mouse.position = Vector2(500, 170) # First visible row.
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


func test_long_machine_and_room_names_fit_a_narrow_directory() -> void:
	var view := SubViewport.new()
	view.size = Vector2i(320, 220)
	tree.root.add_child(view)
	var picker := _mount(view)
	var name := "W".repeat(100) + "0042"
	entry.machine = name
	entry.rooms = PackedStringArray([name, name, name])
	entry.part = "2 of 3"
	picker.open(2, floors, true)
	var plate := picker._plate
	var bounds := plate.get_global_transform_with_canvas() * Rect2(Vector2.ZERO, plate.size)
	check(Rect2(Vector2.ZERO, view.size).encloses(bounds), "header and a complete floor fit")
	for px: int in [17, 22]:
		var text := Picker.fit_name(name, 170, px)
		var width := ThemeDB.fallback_font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, px).x
		check(width <= 170 and text.ends_with("0042") and "…" in text, "show the distinguishing suffix without clipping")
	var caption := picker.arrival(2, entry, 40)
	check(caption.begins_with("Floor 02") and caption.ends_with("0042"), "retain both names at maximum caption size")
	for line in caption.split("\n"):
		check(ThemeDB.fallback_font.get_string_size(line, HORIZONTAL_ALIGNMENT_LEFT, -1, 40).x <= view.size.x, "arrival fits")
	picker.handle(_key(KEY_ENTER))
	check(trips == [2], "open on the physical floor, not the machine ordinal")
	view.free()
