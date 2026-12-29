extends "res://tests/case.gd"

const Comfort = preload("res://core/settings/comfort.gd")
const Presets = preload("res://core/settings/presets.gd")


func test_roaming_interact_preserves_saved_e_and_can_be_rebound() -> void:
	var path := "user://interact-%d.cfg" % Time.get_ticks_usec()
	var cfg := ConfigFile.new()
	cfg.set_value("bindings", "forward", KEY_E)
	check(cfg.save(path) == OK, "saved walk key")
	var prefs := Comfort.new(path)
	var key := InputEventKey.new()
	key.keycode = KEY_E
	check(key.is_action("forward") and not key.is_action("interact"), "keep saved E")
	key.keycode = KEY_W
	check(key.is_action("interact"), "use the vacated key")
	check(prefs.remap("interact", KEY_F), "rebind roaming action")
	prefs = Comfort.new(path)
	key.keycode = KEY_F
	check(key.is_action("interact") and not key.is_action("activate"), "not a seated resume key")
	DirAccess.remove_absolute(path)


func test_ignores_a_retired_notebook_binding() -> void:
	var path := "user://old-notebook-%d.cfg" % Time.get_ticks_usec()
	var cfg := ConfigFile.new()
	cfg.set_value("bindings", "all_notes", KEY_G)
	cfg.set_value("bindings", "forward", KEY_B)
	check(cfg.save(path) == OK, "saved old bindings")
	var prefs := Comfort.new(path)
	check(not prefs.keys.has("all_notes") and not InputMap.has_action("all_notes")
		and not InputMap.has_action("notes_menu"), "old notebook actions are not installed")
	var key := InputEventKey.new()
	key.keycode = KEY_B
	check(key.is_action("forward"), "saved movement binding is unchanged")
	DirAccess.remove_absolute(path)


func test_roaming_talk_and_dismiss_respect_saved_bindings() -> void:
	var path := "user://roaming-%d.cfg" % Time.get_ticks_usec()
	var cfg := ConfigFile.new()
	cfg.set_value("bindings", "forward", KEY_V)
	cfg.set_value("bindings", "left", KEY_X)
	cfg.set_value("bindings", "back", KEY_R)
	check(cfg.save(path) == OK, "saved movement keys")
	var prefs := Comfort.new(path)
	check([prefs.keys.forward, prefs.keys.left, prefs.keys.back] == [KEY_V, KEY_X, KEY_R], "keep existing movement")
	check([prefs.keys.get("talk"), prefs.keys.get("dismiss"), prefs.keys.get("replay")] == [KEY_W, KEY_A, KEY_S], "use vacated shortcuts")
	check(prefs.remap("talk", KEY_A), "swap talk and dismiss")
	check(prefs.remap("replay", KEY_G), "rebind replay")
	prefs = Comfort.new(path)
	check([prefs.keys.get("talk"), prefs.keys.get("dismiss"), prefs.keys.get("replay")] == [KEY_A, KEY_W, KEY_G], "swap and remap survive reload")
	DirAccess.remove_absolute(path)


func test_voice_favorites_shuffle_without_reassigning_known_agents() -> void:
	var path := "user://voices-%d.cfg" % Time.get_ticks_usec()
	var cfg := ConfigFile.new()
	cfg.set_value("comfort", "speak_replies", false)
	cfg.set_value("bindings", "toggle_speech", KEY_V)
	check(cfg.save(path) == OK, "legacy voice settings")
	var prefs := Comfort.new(path)
	check(not prefs.values.has("speak_replies") and not InputMap.has_action("toggle_speech"), "ignore retired voice settings")
	var talk: Key = prefs.keys.talk
	check(talk == KEY_V, "legacy binding does not steal talk")
	check(prefs.favorites == Comfort.DEFAULT_FAVORITES, "six default favorites")
	var assigned := {}
	var used := {}
	for i in prefs.favorites.size():
		var key := "conv:%d" % i
		var voice := prefs.agent_voice(key, {"keyKind":"conv"})
		assigned[key] = voice
		used[voice] = true
	check(used.size() == prefs.favorites.size(), "shuffle exhausts all favorites before repeating")
	var pane := {"machineId":"m", "terminalId":"t", "paneId":"p", "agentKind":"codex"}
	var pane_voice := prefs.agent_voice("pane:first-key", pane)
	prefs.change("voice", 30)
	prefs = Comfort.new(path)
	var reversed := assigned.keys()
	reversed.reverse()
	for key: String in reversed:
		check(prefs.agent_voice(key, {"keyKind":"conv"}) == str(assigned[key]), "restart and reorder keep assigned voice")
	check(prefs.agent_voice("pane:new-key", pane) == pane_voice, "unbound pane identity survives key changes")
	for voice: String in prefs.favorites.duplicate():
		if voice != "george":
			prefs.favorite(voice, false)
	prefs.favorite("george", false)
	prefs = Comfort.new(path)
	check(prefs.favorites == ["george"], "last favorite cannot be removed")
	check(prefs.agent_voice("conv:new", {"keyKind":"conv"}) == "george", "single favorite speaks for everyone")
	check(prefs.number("voice") == 30, "favorite changes preserve volume")
	DirAccess.remove_absolute(path)


func test_saved_v_cannot_arm_the_mic() -> void:
	var path := "user://mic-%d.cfg" % Time.get_ticks_usec()
	var cfg := ConfigFile.new()
	cfg.set_value("bindings", "push_to_talk", KEY_V)
	check(cfg.save(path) == OK, "legacy settings")
	var prefs := Comfort.new(path)
	var key := InputEventKey.new()
	key.pressed = true
	key.keycode = KEY_V
	check(not key.is_action("push_to_talk"), "ordinary V belongs to the prompt")
	key.keycode = KEY_SPACE
	check(not key.is_action("push_to_talk"), "ordinary space")
	key.ctrl_pressed = true
	key.shift_pressed = true
	check(key.is_action("push_to_talk", true), "Ctrl+Shift+Space")
	check(not prefs.remap("push_to_talk", KEY_V), "fixed shortcut is not a single-key binding")
	DirAccess.remove_absolute(path)


func test_settings_coexist_and_remap_without_losing_cancel() -> void:
	var path := "user://comfort-%d.cfg" % Time.get_ticks_usec()
	var prefs := Comfort.new(path)
	check(prefs.number("fov") == 80, "default FOV")
	prefs.change("fov", 110)
	prefs.change("reduce_motion", true)
	prefs.change("card_scale", 200)
	prefs.change("token", "not a preference")
	check(not prefs.remap("forward", KEY_ESCAPE), "always leave")
	check(prefs.remap("forward", KEY_I), "new walk key")
	check(Presets.new(path).save() == OK, "graphics save")
	var next := Comfort.new(path)
	check(next.number("fov") == 100 and next.enabled("reduce_motion") and next.number("card_scale") == 200, "restore and clamp")
	check(not FileAccess.get_file_as_string(path).contains("token"), "only settings")
	var key := InputEventKey.new()
	key.keycode = KEY_I
	check(key.is_action("forward"), "saved binding applies")
	DirAccess.remove_absolute(path)


func test_next_alert_uses_fixed_ctrl_shift_e_chord_and_gamepad_y() -> void:
	var path := "user://alert-%d.cfg" % Time.get_ticks_usec()
	var cfg := ConfigFile.new()
	cfg.set_value("bindings", "next_alert", KEY_G)
	check(cfg.save(path) == OK, "legacy single-key alert binding")
	var prefs := Comfort.new(path)
	var key := InputEventKey.new()
	key.pressed = true
	key.keycode = KEY_G
	check(not key.is_action("next_alert", true), "legacy G does not trigger next_alert")
	key.keycode = KEY_E
	check(not key.is_action("next_alert", true), "ordinary E does not trigger next_alert")
	key.shift_pressed = true
	check(not key.is_action("next_alert", true), "Shift+E belongs to the terminal")
	key.ctrl_pressed = true
	check(key.is_action("next_alert", true), "Ctrl+Shift+E triggers next_alert")
	var pad := InputEventJoypadButton.new()
	pad.button_index = JOY_BUTTON_Y
	check(pad.is_action("next_alert", true), "gamepad jump button is Y")
	check(not prefs.remap("next_alert", KEY_J), "fixed alert chord is not a single-key binding")
	DirAccess.remove_absolute(path)


func test_terminal_font_size_defaults_clamps_and_persists() -> void:
	var path := "user://terminal-font-%d.cfg" % Time.get_ticks_usec()
	var prefs := Comfort.new(path)
	check(prefs.number("terminal_font_size") == 16, "default terminal_font_size is 16")
	prefs.change("terminal_font_size", 4)
	check(prefs.number("terminal_font_size") == 12, "terminal_font_size clamps to minimum 12")
	prefs.change("terminal_font_size", 48)
	check(prefs.number("terminal_font_size") == 28, "terminal_font_size clamps to maximum 28")
	prefs.change("terminal_font_size", 22)
	var reloaded := Comfort.new(path)
	check(reloaded.number("terminal_font_size") == 22, "terminal_font_size persists across save and load")
	DirAccess.remove_absolute(path)


func test_office_and_stand_shortcuts_use_fixed_ctrl_shift_chords() -> void:
	var path := "user://menus-%d.cfg" % Time.get_ticks_usec()
	var cfg := ConfigFile.new()
	var shortcuts := {"floors_menu": KEY_F, "agents_menu": KEY_A, "overview_menu": KEY_O, "prs_board": KEY_P,
		"stand_up": KEY_Q, "jump_back": KEY_LEFT, "jump_forward": KEY_RIGHT}
	for action: String in shortcuts:
		cfg.set_value("bindings", action, KEY_M)
	check(cfg.save(path) == OK, "legacy single-key bindings")
	var prefs := Comfort.new(path)
	for action: String in shortcuts:
		var key := InputEventKey.new()
		key.pressed = true
		key.keycode = KEY_M
		check(not key.is_action(action, true), "legacy M does not trigger " + action)
		key.keycode = shortcuts[action]
		check(not key.is_action(action, true), "ordinary letter does not trigger " + action)
		key.ctrl_pressed = true
		check(not key.is_action(action, true), "Ctrl alone does not trigger " + action)
		key.ctrl_pressed = false
		key.shift_pressed = true
		check(not key.is_action(action, true), "Shift alone does not trigger " + action)
		key.ctrl_pressed = true
		check(key.is_action(action, true), "Ctrl+Shift chord triggers " + action)
		key.alt_pressed = true
		check(not key.is_action(action, true), "extra Alt modifier does not trigger " + action)
		check(not prefs.remap(action, KEY_M), "fixed %s chord is not a single-key binding" % action)
	DirAccess.remove_absolute(path)


func test_terminal_copy_and_paste_use_fixed_ctrl_shift_chords() -> void:
	var path := "user://clipboard-%d.cfg" % Time.get_ticks_usec()
	var cfg := ConfigFile.new()
	cfg.set_value("bindings", "terminal_copy", KEY_Y)
	cfg.set_value("bindings", "terminal_paste", KEY_P)
	check(cfg.save(path) == OK, "saved single-key clipboard bindings")
	var prefs := Comfort.new(path)
	for pair: Array in [["terminal_copy", KEY_C, KEY_Y], ["terminal_paste", KEY_V, KEY_P]]:
		var action: String = pair[0]
		var key := InputEventKey.new()
		key.pressed = true
		key.keycode = pair[2]
		check(not key.is_action(action, true), "%s ignores a saved single key" % action)
		key.keycode = pair[1]
		check(not key.is_action(action, true), "plain letter belongs to the prompt for %s" % action)
		key.ctrl_pressed = true
		check(not key.is_action(action, true), "Ctrl alone stays a terminal control key for %s" % action)
		key.ctrl_pressed = false
		key.shift_pressed = true
		check(not key.is_action(action, true), "Shift alone types a capital for %s" % action)
		key.ctrl_pressed = true
		check(key.is_action(action, true), "Ctrl+Shift triggers %s" % action)
		key.alt_pressed = true
		check(not key.is_action(action, true), "extra Alt does not trigger %s" % action)
		check(not prefs.remap(action, KEY_J), "%s is not a single-key binding" % action)
	DirAccess.remove_absolute(path)


func test_selected_world_defaults_persists_and_rejects_invalid_ids() -> void:
	var path := "user://world-%d.cfg" % Time.get_ticks_usec()
	var prefs := Comfort.new(path)
	check(prefs.world == "meridian", "default world is meridian")
	check(not prefs.values.has("world"), "world stays outside boolean/numeric comfort values")
	check(prefs.set_world("selva"), "valid world identifier is accepted")
	check(prefs.world == "selva", "world updated in memory")
	check(Presets.new(path).save() == OK, "graphics save coexists with world setting")
	var reloaded := Comfort.new(path)
	check(reloaded.world == "selva", "saved world persists across reload")
	for bad: String in ["", "../escape", "two words", "123numeric", "selva/sub", "meridian!"]:
		check(not reloaded.set_world(bad), "reject invalid world id: %s" % bad)
	check(reloaded.world == "selva", "invalid writes keep previous saved world")
	var cfg := ConfigFile.new()
	check(cfg.load(path) == OK, "load raw settings cfg")
	cfg.set_value("world", "selected", "../bad/path")
	check(cfg.save(path) == OK, "write corrupted world value")
	check(Comfort.new(path).world == "meridian", "corrupted saved world falls back to meridian")
	cfg.set_value("world", "selected", 42)
	check(cfg.save(path) == OK, "write non-string world value")
	check(Comfort.new(path).world == "meridian", "non-string saved world falls back to meridian")
	DirAccess.remove_absolute(path)
