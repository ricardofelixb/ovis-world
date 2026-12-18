extends RefCounted

signal changed

const KEYS := {"forward": KEY_W, "back": KEY_S, "left": KEY_A, "right": KEY_D,
	"look_left": KEY_LEFT, "look_right": KEY_RIGHT, "look_up": KEY_UP, "look_down": KEY_DOWN,
	"next_target": KEY_TAB, "activate": KEY_ENTER, "push_to_talk": KEY_V}
const BUTTONS := {"next_target": JOY_BUTTON_RIGHT_SHOULDER, "previous_target": JOY_BUTTON_LEFT_SHOULDER,
	"activate": JOY_BUTTON_A, "back_out": JOY_BUTTON_B, "settings": JOY_BUTTON_START,
	"push_to_talk": JOY_BUTTON_X}
const AXES := [["left", "right"], ["forward", "back"], ["look_left", "look_right"], ["look_up", "look_down"]]
const MOUSE := {"point": MOUSE_BUTTON_LEFT, "drag": MOUSE_BUTTON_RIGHT, "settings": MOUSE_BUTTON_MIDDLE}
const RANGES := {"fov": [70, 100, 1], "sensitivity": [10, 300, 10], "caption_size": [14, 40, 2],
	"card_scale": [100, 200, 10], "master": [0, 100, 5], "ambience": [0, 100, 5], "voice": [0, 100, 5]}
var values := {"fov": 80, "sensitivity": 100, "invert_y": false, "gamepad": true,
	"captions": true, "caption_size": 20, "card_scale": 100, "reduce_motion": false,
	"reduce_flashes": false, "terminal_high_contrast": false, "toggle_push_to_talk": false,
	"master": 100, "ambience": 100, "voice": 100}
var keys := KEYS.duplicate()
var _path: String


func _init(path := "user://settings.cfg") -> void:
	_path = path
	var cfg := ConfigFile.new()
	if cfg.load(path) == OK:
		for name: String in values:
			var section := "graphics" if name == "reduce_flashes" else "comfort"
			_assign(name, cfg.get_value(section, name, values[name]))
		for action: String in keys:
			var code: Variant = cfg.get_value("bindings", action, keys[action])
			if code is int and code not in [KEY_NONE, KEY_ESCAPE, KEY_F7]:
				keys[action] = code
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
		_save(name)


func remap(action: String, code: Key) -> bool:
	if action not in keys or code in [KEY_NONE, KEY_ESCAPE, KEY_F7, KEY_SHIFT, KEY_CTRL, KEY_ALT, KEY_META]:
		return false
	var other: Variant = keys.find_key(code)
	if other != null:
		keys[other] = keys[action]
	keys[action] = code
	_bind()
	_save()
	return true


func _save(changed_name: String = "") -> void:
	var cfg := ConfigFile.new()
	if cfg.load(_path) in [OK, ERR_FILE_NOT_FOUND]:
		for name: String in values:
			if name == "reduce_flashes" and name != changed_name:
				continue
			cfg.set_value("graphics" if name == "reduce_flashes" else "comfort", name, values[name])
		for action: String in keys:
			cfg.set_value("bindings", action, keys[action])
		if cfg.save(_path) != OK:
			push_warning("Could not save controls")
	changed.emit()


func _bind() -> void:
	for action: String in keys.keys() + BUTTONS.keys() + MOUSE.keys():
		if not InputMap.has_action(action):
			InputMap.add_action(action, 0.18)
		InputMap.action_erase_events(action)
	for action: String in keys:
		var key := InputEventKey.new()
		key.keycode = keys[action]
		InputMap.action_add_event(action, key)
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
		if index == -1:
			index = AudioServer.bus_count
			AudioServer.add_bus()
			AudioServer.set_bus_name(index, bus)
		var volume: int = values[bus.to_lower()]
		var gain := volume / 100.0
		var db := linear_to_db(maxf(gain, 0.00001))
		if bus == "Ambience":
			db += duck
		AudioServer.set_bus_volume_db(index, db)
