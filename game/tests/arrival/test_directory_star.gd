extends "res://tests/case.gd"

const Picker = preload("res://core/arrival/floor_picker.gd")
const Preference = preload("res://core/arrival/starting_floor.gd")
const Comfort = preload("res://core/settings/comfort.gd")

var path := "user://star-%d.json" % Time.get_ticks_usec()
var seats := Preference.Seating.new()
var view := SubViewport.new()
var picker := Picker.new()
var entry := Picker.Floor.new("Orchard", PackedStringArray(["Atlas", "", ""]))
var floors: Array[Picker.Floor] = [entry, entry, entry]
var trips: Array[int] = []


func _open() -> void:
	view.size = Vector2i(640, 460)
	(Engine.get_main_loop() as SceneTree).root.add_child(view)
	view.add_child(picker)
	seats.reconcile({}, "", Vector2i.ZERO, {"a":{"state":"connected"}, "b":{"state":"connected"}, "c":{"state":"connected"}})
	picker.preference = Preference.new(seats, path)
	picker.chosen.connect(func(number: int) -> void: trips.append(number))
	picker.cancelled.connect(func() -> void: trips.append(0))
	picker.open(1, floors, true)


func _key(code: Key) -> InputEventKey:
	var key := InputEventKey.new()
	key.keycode = code
	key.pressed = true
	return key


func test_click_and_toggle_selected_after_scroll() -> void:
	_open()
	var mouse := InputEventMouseButton.new()
	mouse.pressed = true
	mouse.button_index = MOUSE_BUTTON_WHEEL_DOWN
	picker.handle(mouse)
	mouse.button_index = MOUSE_BUTTON_LEFT
	mouse.position = Vector2(550, 308) # Centre of the second visible star.
	picker.handle(mouse)
	check(Preference.new(seats, path).resolve() == 3, "star hit targets the displayed floor")
	picker.handle(_key(KEY_F))
	check(not FileAccess.file_exists(path), "keyboard clears the selected star")
	picker.handle(_key(KEY_UP))
	var button := InputEventJoypadButton.new()
	button.button_index = JOY_BUTTON_Y
	button.pressed = true
	picker.handle(button)
	check(picker.visible and trips.is_empty() and Preference.new(seats, path).resolve() == 2, "toggle never travels or closes")
	button.button_index = JOY_BUTTON_A
	picker.handle(button)
	check(trips == [2], "activation still travels")
	DirAccess.remove_absolute(path)
	view.free()


func test_placeholder_without_a_star_keeps_the_whole_row_clickable() -> void:
	_open()
	seats.reconcile({})
	picker.update_floors(1, [entry])
	var mouse := InputEventMouseButton.new()
	mouse.pressed = true
	mouse.button_index = MOUSE_BUTTON_LEFT
	mouse.position = Vector2(550, 246)
	picker.handle(mouse)
	check(trips == [1] and not FileAccess.file_exists(path), "no invisible hit target on an unowned floor")
	view.free()


func test_remaps_take_precedence_and_failed_replace_keeps_old_star() -> void:
	_open()
	var controls := Comfort.new(path + ".cfg")
	controls.remap("interact", KEY_F)
	controls.remap("activate", KEY_R)
	picker.handle(_key(KEY_F))
	picker.open(2, floors, true)
	picker.handle(_key(KEY_R))
	check(trips == [1, 2] and not FileAccess.file_exists(path), "remapped keys are travel only")
	picker.open(1, floors, true)
	picker.handle(_key(KEY_G))
	check(picker.preference.resolve() == 1, "another shortcut remains available")
	DirAccess.make_dir_absolute(path + ".tmp")
	picker.handle(_key(KEY_DOWN))
	picker.handle(_key(KEY_G))
	check(picker.preference.resolve() == 1 and Preference.new(seats, path).resolve() == 1, "no false star on write failure")
	DirAccess.remove_absolute(path + ".tmp")
	DirAccess.remove_absolute(path)
	DirAccess.remove_absolute(path + ".cfg")
	Comfort.new()
	view.free()
