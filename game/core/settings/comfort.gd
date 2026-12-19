extends RefCounted

signal changed

const KEYS := {"forward": KEY_W, "back": KEY_S, "left": KEY_A, "right": KEY_D,
	"look_left": KEY_LEFT, "look_right": KEY_RIGHT, "look_up": KEY_UP, "look_down": KEY_DOWN,
	"next_target": KEY_TAB, "activate": KEY_ENTER, "interact": KEY_E}
const BUTTONS := {"next_target": JOY_BUTTON_RIGHT_SHOULDER, "previous_target": JOY_BUTTON_LEFT_SHOULDER,
	"activate": JOY_BUTTON_A, "back_out": JOY_BUTTON_B, "settings": JOY_BUTTON_START,
	"push_to_talk": JOY_BUTTON_X, "next_alert": JOY_BUTTON_Y}
const AXES := [["left", "right"], ["forward", "back"], ["look_left", "look_right"], ["look_up", "look_down"]]
const MOUSE := {"point": MOUSE_BUTTON_LEFT, "drag": MOUSE_BUTTON_RIGHT, "settings": MOUSE_BUTTON_MIDDLE}
const RANGES := {"fov": [70, 100, 1], "sensitivity": [10, 300, 10], "caption_size": [14, 40, 2],
	"card_scale": [100, 200, 10], "terminal_font_size": [12, 28, 1],
	"master": [0, 100, 5], "ambience": [0, 100, 5], "voice": [0, 100, 5]}
var values := {"fov": 80, "sensitivity": 100, "invert_y": false, "gamepad": true,
	"captions": true, "caption_size": 20, "card_scale": 100, "terminal_font_size": 16,
	"reduce_motion": false, "speak_replies": true, "conversation_view": true,
	"terminal_high_contrast": false, "toggle_push_to_talk": false,
	"master": 100, "ambience": 100, "voice": 100}
var keys := KEYS.duplicate()
var _path: String


func _init(path := "user://settings.cfg") -> void:
	_path = path
	var cfg := ConfigFile.new()
	if cfg.load(path) == OK:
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


func _save() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(_path) in [OK, ERR_FILE_NOT_FOUND]:
		for name: String in values:
			cfg.set_value("comfort", name, values[name])
		for action: String in keys:
			cfg.set_value("bindings", action, keys[action])
		if cfg.save(_path) != OK:
			push_warning("Could not save controls")
	changed.emit()


func _bind() -> void:
	for action: String in keys.keys() + BUTTONS.keys() + MOUSE.keys() + ["floors_menu"]:
		if not InputMap.has_action(action):
			InputMap.add_action(action, 0.18)
		InputMap.action_erase_events(action)
	for action: String in keys:
		var key := InputEventKey.new()
		key.keycode = keys[action]
		InputMap.action_add_event(action, key)
	# These chords must never be replaced by a saved single-key binding.
	var talk := InputEventKey.new()
	talk.keycode = KEY_SPACE
	talk.ctrl_pressed = true
	talk.shift_pressed = true
	InputMap.action_add_event("push_to_talk", talk)
	var alert := InputEventKey.new()
	alert.keycode = KEY_E
	alert.ctrl_pressed = true
	alert.shift_pressed = true
	InputMap.action_add_event("next_alert", alert)
	var floors := InputEventKey.new()
	floors.keycode = KEY_F
	floors.ctrl_pressed = true
	floors.shift_pressed = true
	InputMap.action_add_event("floors_menu", floors)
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
