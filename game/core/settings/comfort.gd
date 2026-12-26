extends RefCounted

signal changed

const KEYS := {"forward": KEY_W, "back": KEY_S, "left": KEY_A, "right": KEY_D,
	"look_left": KEY_LEFT, "look_right": KEY_RIGHT, "look_up": KEY_UP, "look_down": KEY_DOWN,
	"next_target": KEY_TAB, "activate": KEY_ENTER, "interact": KEY_E,
	"talk": KEY_V, "replay": KEY_R, "dismiss": KEY_X, "all_notes": KEY_B}
const BUTTONS := {"next_target": JOY_BUTTON_RIGHT_SHOULDER, "previous_target": JOY_BUTTON_LEFT_SHOULDER,
	"activate": JOY_BUTTON_A, "back_out": JOY_BUTTON_B, "settings": JOY_BUTTON_START,
	"push_to_talk": JOY_BUTTON_X, "next_alert": JOY_BUTTON_Y}
const AXES := [["left", "right"], ["forward", "back"], ["look_left", "look_right"], ["look_up", "look_down"]]
# These Ctrl+Shift chords must never be replaced by a saved single-key binding.
const CHORDS := {"push_to_talk": KEY_SPACE, "next_alert": KEY_E, "floors_menu": KEY_F,
	"agents_menu": KEY_A, "overview_menu": KEY_O, "prs_board": KEY_P, "notes_menu": KEY_N, "stand_up": KEY_Q,
	"jump_back": KEY_LEFT, "jump_forward": KEY_RIGHT,
	"terminal_copy": KEY_C, "terminal_paste": KEY_V}
const MOUSE := {"point": MOUSE_BUTTON_LEFT, "drag": MOUSE_BUTTON_RIGHT, "settings": MOUSE_BUTTON_MIDDLE}
const RANGES := {"fov": [70, 100, 1], "sensitivity": [10, 300, 10], "caption_size": [14, 40, 2],
	"card_scale": [100, 200, 10], "terminal_font_size": [12, 28, 1],
	"master": [0, 100, 5], "ambience": [0, 100, 5], "voice": [0, 100, 5]}
const VOICES := ["alba", "anna", "azelma", "bill_boerst", "caro_davy", "charles", "cosette", "eponine", "eve",
	"fantine", "george", "jane", "jean", "javert", "marius", "mary", "michael", "paul", "peter_yearsley", "stuart_bell", "vera"]
const DEFAULT_FAVORITES := ["george", "alba", "anna", "charles", "eve", "michael"]
const DEFAULT_WORLD := "meridian"
var world := DEFAULT_WORLD
var favorites: Array = DEFAULT_FAVORITES.duplicate()
var hidden_machines: Array[String] = []
var _voice_assignments := {}
var _temporary_voices := {}
var _voice_bag: Array = []
var values := {"fov": 80, "sensitivity": 100, "invert_y": false, "gamepad": true,
	"captions": true, "caption_size": 20, "card_scale": 100, "terminal_font_size": 16,
	"reduce_motion": false,
	"terminal_high_contrast": false, "toggle_push_to_talk": false,
	"master": 100, "ambience": 100, "voice": 100}
var keys := KEYS.duplicate()
var _path: String


func _init(path := "user://settings.cfg") -> void:
	_path = path
	var cfg := ConfigFile.new()
	if cfg.load(path) == OK:
		var saved_world: Variant = cfg.get_value("world", "selected", DEFAULT_WORLD)
		if _valid_world_id(saved_world):
			world = str(saved_world)
		var saved := _voice_list(cfg.get_value("speech", "favorites", []), VOICES)
		if not saved.is_empty():
			favorites = saved
		_voice_bag = _voice_list(cfg.get_value("speech", "remaining", []), favorites)
		var hidden_saved: Variant = cfg.get_value("machines", "hidden", [])
		if hidden_saved is Array:
			for entry: Variant in hidden_saved:
				if _valid_digest(entry):
					var digest := str(entry).to_lower()
					if digest not in hidden_machines:
						hidden_machines.append(digest)
		var assignments: Variant = cfg.get_value("speech", "assignments", {})
		if assignments is Dictionary:
			for id: Variant in assignments:
				if id is String and str(id).length() == 64 and assignments[id] in favorites:
					_voice_assignments[id] = assignments[id]
		for name: String in values:
			_assign(name, cfg.get_value("comfort", name, values[name]))
		for action: String in keys:
			var code: Variant = cfg.get_value("bindings", action, keys[action])
			if code is int and code not in [KEY_NONE, KEY_ESCAPE, KEY_F7]:
				# A saved binding can already own a new action's default key.
				var binding: int = code
				_swap(action, binding)
	_bind()


func number(name: String) -> int:
	return values[name]


func enabled(name: String) -> bool:
	return values[name]


func _assign(name: String, value: Variant) -> void:
	if name in RANGES and value is int:
		var bounds: Array = RANGES[name]
		var low: int = bounds[0]
		var high: int = bounds[1]
		var number: int = value
		values[name] = clampi(number, low, high)
	elif name in values and name not in RANGES and value is bool:
		values[name] = value


func change(name: String, value: Variant) -> void:
	if name in values:
		_assign(name, value)
		if name == "gamepad":
			_bind()
		_save()


func _voice_list(entries: Variant, allowed: Array) -> Array:
	var list := []
	if entries is Array:
		for voice: Variant in entries:
			if voice in allowed and not voice in list:
				list.append(voice)
	return list


static func _valid_digest(text: Variant) -> bool:
	if not text is String:
		return false
	var digest: String = text
	return digest.length() == 64 and ("0x" + digest).is_valid_hex_number(true)


static func _valid_world_id(value: Variant) -> bool:
	if not (value is String or value is StringName):
		return false
	var id := str(value)
	return not id.is_empty() and id.is_valid_ascii_identifier()


func set_world(world_id: String) -> bool:
	if not _valid_world_id(world_id):
		return false
	if world_id == world:
		return true
	world = world_id
	_save()
	return true


func is_machine_hidden(machine_id: String) -> bool:
	if machine_id.strip_edges().is_empty():
		return false
	return machine_id.sha256_text() in hidden_machines


func is_agent_hidden(agent: Dictionary) -> bool:
	var machine: Variant = agent.get("machineId")
	return machine is String and is_machine_hidden(str(machine))


func set_machine_hidden(machine_id: String, hidden: bool) -> void:
	if machine_id.strip_edges().is_empty():
		return
	var digest := machine_id.sha256_text()
	var exists := digest in hidden_machines
	if hidden == exists:
		return
	if hidden:
		hidden_machines.append(digest)
	else:
		hidden_machines.erase(digest)
	_save()


func favorite(voice: String, on: bool) -> void:
	if not voice in VOICES or on == (voice in favorites) or (not on and favorites.size() == 1):
		return
	if on:
		favorites.append(voice)
		if not _voice_bag.is_empty():
			_voice_bag.insert(randi_range(0, _voice_bag.size()), voice)
	else:
		favorites.erase(voice)
		_voice_bag.erase(voice)
		for assignments: Dictionary in [_voice_assignments, _temporary_voices]:
			for id: String in assignments.keys():
				if assignments[id] == voice:
					assignments.erase(id)
	_save()


func agent_voice(key: String, row: Dictionary) -> String:
	var id := ""
	if row.get("keyKind") == "conv" and key.begins_with("conv:"):
		id = key.sha256_text()
	elif row.get("machineId") and row.get("terminalId") and row.get("paneId"):
		id = JSON.stringify([row.machineId, row.terminalId, row.paneId, row.get("agentKind")]).sha256_text()
	var assignments := _temporary_voices if id.is_empty() else _voice_assignments
	if id.is_empty():
		id = key
	if assignments.has(id):
		return assignments[id]
	if _voice_bag.is_empty():
		_voice_bag = favorites.duplicate()
		_voice_bag.shuffle()
	var voice: String = _voice_bag.pop_back()
	assignments[id] = voice
	_save(false)
	return voice


func key_label(action: String) -> String:
	var code: Key = keys[action]
	return OS.get_keycode_string(code)


func remap(action: String, code: Key) -> bool:
	if action not in keys or code in [KEY_NONE, KEY_ESCAPE, KEY_F7, KEY_SHIFT, KEY_CTRL, KEY_ALT, KEY_META]:
		return false
	_swap(action, code)
	_bind()
	_save()
	return true


func _swap(action: String, code: int) -> void:
	var other: Variant = keys.find_key(code)
	if other != null:
		keys[other] = keys[action]
	keys[action] = code


func _save(notify := true) -> void:
	var cfg := ConfigFile.new()
	if cfg.load(_path) in [OK, ERR_FILE_NOT_FOUND]:
		cfg.set_value("world", "selected", world)
		cfg.set_value("speech", "favorites", favorites)
		cfg.set_value("speech", "assignments", _voice_assignments)
		cfg.set_value("speech", "remaining", _voice_bag)
		cfg.set_value("machines", "hidden", hidden_machines)
		for name: String in values:
			cfg.set_value("comfort", name, values[name])
		for action: String in keys:
			cfg.set_value("bindings", action, keys[action])
		if cfg.save(_path) != OK:
			push_warning("Could not save controls")
	if notify:
		changed.emit()


func _bind() -> void:
	for action: String in keys.keys() + BUTTONS.keys() + MOUSE.keys() + CHORDS.keys():
		if not InputMap.has_action(action):
			InputMap.add_action(action, 0.18)
		InputMap.action_erase_events(action)
	for action: String in keys:
		var key := InputEventKey.new()
		key.keycode = keys[action]
		InputMap.action_add_event(action, key)
	for action: String in CHORDS:
		var chord := InputEventKey.new()
		chord.keycode = CHORDS[action]
		chord.ctrl_pressed = true
		chord.shift_pressed = true
		InputMap.action_add_event(action, chord)
	for action: String in MOUSE:
		var click := InputEventMouseButton.new()
		click.button_index = MOUSE[action]
		InputMap.action_add_event(action, click)
	if not values.gamepad:
		return
	for action: String in BUTTONS:
		var button := InputEventJoypadButton.new()
		button.button_index = BUTTONS[action]
		InputMap.action_add_event(action, button)
	for i in AXES.size():
		for side in 2:
			var motion := InputEventJoypadMotion.new()
			motion.axis = i as JoyAxis
			motion.axis_value = -1 if side == 0 else 1
			var action: String = AXES[i][side]
			InputMap.action_add_event(action, motion)


func mix(duck: float = 0.0) -> void:
	for bus: String in ["Master", "Ambience", "Voice"]:
		var index := AudioServer.get_bus_index(bus)
		var volume: int = values[bus.to_lower()]
		var gain := volume / 100.0
		var db := linear_to_db(maxf(gain, 0.00001))
		if bus == "Ambience":
			db += duck
		AudioServer.set_bus_volume_db(index, db)
