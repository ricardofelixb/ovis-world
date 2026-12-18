extends "res://tests/case.gd"

const TimeOfDay = preload("res://worlds/meridian/time_of_day.gd")


func test_local_clock_and_repeatable_overrides() -> void:
	var clock := TimeOfDay.new()
	var now := Time.get_time_dict_from_system()
	var local := int(now.hour) + int(now.minute) / 60.0 + int(now.second) / 3600.0
	check(absf(wrapf(clock.hour - local, -12, 12)) < 2.0 / 3600, "Default to local civil time")
	for hour: float in [7.5, 13.0, 18.75, 23.0, 2.0, 0.0]:
		clock.set_override(hour)
		check(clock.hour == hour, "Hold fractional hour for captures")
		check(clock.night == (hour < 6.25 or hour >= 18.75), "Choose the right bake")
	clock.set_override(26.0)
	check(clock.hour == 2.0, "Wrap across midnight")


func test_swap_is_centered_in_a_twenty_second_fade_in_both_directions() -> void:
	var clock := TimeOfDay.new()
	for boundary: float in [6.25, 18.75]:
		clock.set_override(boundary - 10.0 / 3600)
		var before := clock.house
		var exposure := clock.exposure
		clock.set_override(boundary)
		check(is_equal_approx(clock.house, 0.5), "Half-lit pendants at switch")
		check(clock.exposure < exposure, "Exposure dip covers the lightmap change")
		clock.set_override(boundary + 10.0 / 3600)
		check(absf(clock.house - before) > 0.999, "Full fade over twenty seconds")
