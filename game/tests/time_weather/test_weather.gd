extends "res://tests/case.gd"

const Weather = preload("res://worlds/meridian/weather.gd")

var flashes := 0


func test_fixed_weather_blends_from_the_current_rain_level() -> void:
	var sky := Weather.new(41)
	sky.set_state(&"clear", 0)
	sky.set_state(&"rain", 10)
	sky.advance(5)
	check(is_equal_approx(sky.rain, 0.5), "Halfway into rain")
	sky.set_state(&"drizzle", 3)
	check(is_equal_approx(sky.rain, 0.5), "No pop if interrupted")
	sky.advance(3600)
	check(sky.rain > 0 and sky.rain < 0.5, "Fixed drizzle stays put")
	sky.set_state(&"overcast", 0)
	check(sky.rain == 0 and sky.cloud > 0.5, "Overcast is dry")


func test_reduce_flashes_suppresses_the_event_and_clears_active_lightning() -> void:
	var sky := Weather.new(41)
	sky.lightning.connect(func() -> void: flashes += 1)
	sky.set_state(&"rain", 0)
	for second in 600:
		sky.advance(1)
		if flashes:
			break
	check(flashes == 1 and sky.flash > 0, "Rain can reach lightning")
	sky.reduce_flashes = true
	check(sky.flash == 0, "Cancel even an active pulse")
	flashes = 0
	for second in 3600:
		sky.advance(1)
	check(flashes == 0 and sky.flash == 0, "No lightning while reduced")
