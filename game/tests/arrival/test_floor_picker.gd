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


func test_new_workspace_action_uses_button_and_shortcut_only_for_drive_floors() -> void:
	var path := "user://lift-new-%d.cfg" % Time.get_ticks_usec()
	var controls := Comfort.new(path)
	var view := SubViewport.new()
	view.size = Vector2i(640, 460)
	tree.root.add_child(view)
	var picker := _mount(view)
	var requests: Array[int] = []
	picker.new_workspace.connect(func(number: int) -> void: requests.append(number))
	var readonly_floor := Picker.Floor.new("Watch", PackedStringArray(["A", "B", "C"]), false)
	var full_drive := Picker.Floor.new("Sky", PackedStringArray(["A", "B", "C"]), true)
	picker.open(1, [readonly_floor, full_drive], true)
	# Non-drive floor ignores shortcut and button area.
	picker.handle(_key(KEY_N))
	picker.handle(_button(JOY_BUTTON_X))
	check(picker.visible and requests.is_empty(), "watch-only floor cannot open new workspace")
	# Move to full drive floor (all 3 rooms occupied).
	picker.handle(_key(KEY_DOWN))
	picker.handle(_key(KEY_N))
	check(not picker.visible and requests == [2] and trips.is_empty(), "N shortcut closes picker and emits floor number")
	# Click the footer button directly on the drive floor.
	picker.open(2, [readonly_floor, full_drive], true)
	var box: Rect2 = picker._new_workspace_box()
	var center: Vector2 = picker._plate.get_global_transform_with_canvas() * box.get_center()
	var click := InputEventMouseButton.new()
	click.position = center
	click.pressed = true
	click.button_index = MOUSE_BUTTON_LEFT
	picker.handle(click)
	check(not picker.visible and requests == [2, 2], "clicking New workspace emits the highlighted drive floor")
	# Remapped interact key takes precedence over N.
	check(controls.remap("interact", KEY_N), "remap interact to N")
	picker.open(2, [readonly_floor, full_drive], true)
	picker.handle(_key(KEY_N))
	check(trips == [2] and requests == [2, 2], "remapped interact travels instead of new workspace")
	picker.open(2, [readonly_floor, full_drive], true)
	picker.handle(_key(KEY_W))
	check(not picker.visible and requests == [2, 2, 2], "fallback shortcut opens new workspace")
	DirAccess.remove_absolute(path)
	Comfort.new()
	view.free()


func test_compact_idle_rows_and_mixed_height_scrolling_hit_test() -> void:
	var view := SubViewport.new()
	view.size = Vector2i(640, 680)
	tree.root.add_child(view)
	var picker := _mount(view)
	var vps1 := Picker.Floor.new("vps", PackedStringArray(["ovis", "", ""]))
	vps1.part = "1 of 2"
	var vps2 := Picker.Floor.new("vps", PackedStringArray(["agents-app", "banx-app", "Hidden"]))
	vps2.part = "2 of 2"
	var omarchy := Picker.Floor.new("omarchy", PackedStringArray(["ovis-world", "orchestrator", ""]))
	var idle_a := Picker.Floor.new("ricardos-mac-mini", PackedStringArray(["", "", ""]))
	var idle_b := Picker.Floor.new("omarchybook", PackedStringArray(["", "", ""]))
	var mixed: Array[Picker.Floor] = [vps1, vps2, omarchy, idle_a, idle_b]
	check(Picker.active_rooms(vps1) == PackedStringArray(["ovis"]), "active_rooms omits empty slots")
	check(Picker.active_rooms(omarchy) == PackedStringArray(["ovis-world", "orchestrator"]), "active_rooms preserves active order")
	check(Picker.active_rooms(idle_a).is_empty(), "idle machine has no active workspaces")
	picker.open(1, mixed, true)
	check(picker._row(3).size.y < picker._row(0).size.y, "idle machine row collapses below active row")
	check(picker._row(0).size.y < picker._row(2).size.y, "one-workspace row is shorter than two-workspace row")
	check(picker._row(2).size.y < picker._row(1).size.y, "two-workspace row is shorter than three-workspace row")
	# Click the compact idle machine row directly.
	var click := InputEventMouseButton.new()
	click.pressed = true
	click.button_index = MOUSE_BUTTON_LEFT
	click.position = picker._plate.get_global_transform_with_canvas() * picker._row(3).get_center()
	picker.handle(click)
	check(trips == [4], "clicking compact idle row selects floor 4")
	# Short viewport scrolls mixed-height rows and keeps the last compact row clickable.
	view.size = Vector2i(640, 320)
	picker.open(1, mixed, true)
	for _i in 4:
		picker.handle(_key(KEY_DOWN))
	var last_idx: int = 5 - picker._first
	var last_row: Rect2 = picker._row(last_idx)
	check(last_row.end.y <= picker._plate.size.y, "scrolled last row stays inside plate")
	click.position = picker._plate.get_global_transform_with_canvas() * last_row.get_center()
	picker.handle(click)
	check(trips == [4, 5], "clicking scrolled compact row picks floor 5")
	view.free()


func test_ctrl_shift_f_toggles_picker_closed_without_starring_or_choosing() -> void:
	var path := "user://lift-chord-%d.cfg" % Time.get_ticks_usec()
	var controls := Comfort.new(path)
	var picker := _mount(tree.root)
	var chord := InputEventKey.new()
	chord.keycode = KEY_F
	chord.ctrl_pressed = true
	chord.shift_pressed = true
	chord.pressed = true
	# Echo while open is consumed without closing or choosing.
	picker.open(2, floors, true)
	chord.echo = true
	check(picker.handle(chord) and picker.visible and trips.is_empty(), "echo Ctrl+Shift+F stays open")
	# Non-echo Ctrl+Shift+F closes and emits cancelled, even when interact is remapped to F.
	check(controls.remap("interact", KEY_F), "remap interact to F")
	chord.echo = false
	check(picker.handle(chord) and not picker.visible and trips == [0],
		"Ctrl+Shift+F closes picker instead of choosing remapped interact")
	DirAccess.remove_absolute(path)
	Comfort.new()
	picker.free()
