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


func _open(count := 3, height := 460) -> void:
	view.size = Vector2i(640, height)
	(Engine.get_main_loop() as SceneTree).root.add_child(view)
	view.add_child(picker)
	var machines := {}
	floors.clear()
	for i in count:
		machines["m%d" % i] = {"state":"connected"}
		floors.append(entry)
	seats.reconcile({}, "", Vector2i.ZERO, machines)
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
	_open(5)
	var mouse := InputEventMouseButton.new()
	mouse.pressed = true
	mouse.button_index = MOUSE_BUTTON_WHEEL_DOWN
	picker.handle(mouse)
	check(picker._first == 2, "wheel down scrolls displayed list")
	mouse.button_index = MOUSE_BUTTON_LEFT
	var star_box: Rect2 = picker._star_box(picker._row(1))
	mouse.position = picker._plate.get_global_transform_with_canvas() * star_box.get_center()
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


func test_star_shows_only_on_starting_floor_and_selected_or_hovered_row() -> void:
	_open(4, 560)
	check(picker.preference.toggle(3), "star floor 3 as starting floor")
	check(picker.shows_star(1), "selected row shows star")
	check(not picker.shows_star(2), "unselected non-starting row hides star")
	check(picker.shows_star(3), "starting floor keeps star when unselected")
	check(not picker.shows_star(4), "other unselected row hides star")
	picker.handle(_key(KEY_DOWN))
	check(not picker.shows_star(1) and picker.shows_star(2) and picker.shows_star(3), "keyboard navigation moves star visibility")
	var motion := InputEventMouseMotion.new()
	motion.position = picker._plate.get_global_transform_with_canvas() * picker._row(3).get_center()
	picker.handle(motion)
	check(picker.shows_star(4) and not picker.shows_star(2) and picker.shows_star(3), "hovering a row reveals its star while starting floor stays starred")
	DirAccess.remove_absolute(path)
	view.free()


func test_placeholder_without_a_star_keeps_the_whole_row_clickable() -> void:
	_open()
	seats.reconcile({})
	picker.update_floors(1, [entry])
	var mouse := InputEventMouseButton.new()
	mouse.pressed = true
	mouse.button_index = MOUSE_BUTTON_LEFT
	mouse.position = picker._plate.get_global_transform_with_canvas() * picker._star_box(picker._row(0)).get_center()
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


func test_ctrl_shift_f_closes_picker_without_toggling_star() -> void:
	_open(3)
	var chord := _key(KEY_F)
	chord.ctrl_pressed = true
	chord.shift_pressed = true
	check(picker.handle(chord) and not picker.visible and trips == [0], "Ctrl+Shift+F closes and cancels")
	check(not FileAccess.file_exists(path) and picker.preference.resolve() == 0,
		"Ctrl+Shift+F does not star the selected floor")
	picker.open(1, floors, true)
	picker.handle(_key(KEY_F))
	check(picker.visible and picker.preference.resolve() == 1, "plain F still stars the selected floor")
	picker.handle(chord)
	check(not picker.visible and picker.preference.resolve() == 1,
		"Ctrl+Shift+F closes without clearing an existing star")
	DirAccess.remove_absolute(path)
	view.free()
