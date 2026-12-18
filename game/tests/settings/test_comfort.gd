extends "res://tests/case.gd"

const Comfort = preload("res://core/settings/comfort.gd")
const Presets = preload("res://core/settings/presets.gd")
const Weather = preload("res://worlds/meridian/weather.gd")


func test_settings_coexist_and_remap_without_losing_cancel() -> void:
	var path := "user://comfort-%d.cfg" % Time.get_ticks_usec()
	var prefs := Comfort.new(path)
	check(prefs.number("fov") == 80, "default FOV")
	prefs.change("fov", 110)
	prefs.change("reduce_motion", true)
	prefs.change("reduce_flashes", true)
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
	var weather := Weather.new(41)
	weather.reduce_flashes = next.values.reduce_flashes
	weather.set_state(&"rain", 0)
	weather.advance(301)
	check(weather.flash == 0, "no lightning")
	DirAccess.remove_absolute(path)
