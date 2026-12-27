extends "res://tests/case.gd"

const Presets = preload("res://core/settings/presets.gd")
const GraphicsCard = preload("res://core/settings/graphics_card.gd")
const SessionState = preload("res://core/session.gd")

var refresh := 359.95


func test_fps_limit_follows_the_display_without_losing_the_saved_cap() -> void:
	var root := (Engine.get_main_loop() as SceneTree).root
	var session := root.get_node("Session") as SessionState
	var previous := session.graphics
	var previous_limit := Engine.max_fps
	var file := "user://test-fps-%s.cfg" % Time.get_ticks_usec()
	Engine.max_fps = 0
	session.graphics = Presets.new(file)
	var card := _open(root)
	var slider := card.find_child("FPSLimitSlider", true, false) as HSlider
	var label := card.find_child("FPSLimitLabel", true, false) as Label
	check(slider != null and label != null, "Graphics has an FPS limit slider")
	if slider and label:
		_choose_limit(card, slider, label, file)
		session.graphics.select("low")
		session.graphics.save()
		card.free()
		Engine.max_fps = 0
		session.graphics = Presets.new(file)
		refresh = 59.94
		card = _open(root)
		_check_restored_limit(card, file)
	card.free()
	session.graphics = previous
	Engine.max_fps = previous_limit
	if FileAccess.file_exists(file):
		DirAccess.remove_absolute(file)


func _choose_limit(card: GraphicsCard, slider: HSlider, label: Label, file: String) -> void:
	check(slider.min_value == 30 and slider.max_value == 361 and slider.step == 1, "30 through 360 plus Unlimited")
	check(slider.value == 361 and label.text == "FPS limit    Unlimited" and Engine.max_fps == 0, "uncapped by default")
	slider.drag_started.emit()
	slider.value = 45
	check(Engine.max_fps == 0 and not FileAccess.file_exists(file), "preview without applying or saving")
	slider.value = 30
	card.hide()
	card.show()
	check(Engine.max_fps == 30 and label.text == "FPS limit    30", "apply the minimum")
	slider.value = 360
	check(Engine.max_fps == 360 and label.text == "FPS limit    360", "cap at the refresh rate")
	check(Presets.new(file).fps_limit == 360, "slider saves the selected rate")


func _check_restored_limit(card: GraphicsCard, file: String) -> void:
	var slider := card.find_child("FPSLimitSlider", true, false) as HSlider
	check(Engine.max_fps == 60 and slider.value == 60, "apply the saved cap on a slower screen at startup")
	card.hide()
	refresh = 540.0
	card.show()
	check(slider.max_value == 541 and slider.value == 360 and Engine.max_fps == 360, "restore the preferred cap")
	slider.value = 540
	check(Engine.max_fps == 540, "rates above 360 are selectable")
	slider.value = slider.max_value
	check(Engine.max_fps == 0, "the last step removes the cap")
	card.hide()
	refresh = -1.0
	card.show()
	check(slider.max_value == 61 and slider.value == 61 and Engine.max_fps == 0, "unknown rate keeps Unlimited")
	var config := ConfigFile.new()
	check(config.load(file) == OK, "read saved graphics settings")
	var saved: int = config.get_value("graphics", "fps_limit", -1)
	check(saved == 0, "save Unlimited independently of Hz")


func _open(root: Window) -> GraphicsCard:
	var card := GraphicsCard.new()
	card.refresh_rate = func() -> float: return refresh
	root.add_child(card)
	return card
