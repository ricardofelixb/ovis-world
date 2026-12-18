extends Node3D


func set_time_weather(hour: float, weather: StringName) -> void:
	var sun := $Sun as DirectionalLight3D
	var daylight := clampf(sin((hour - 6.0) * PI / 12.0), 0.0, 1.0)
	sun.light_energy = 0.4 + daylight * (0.9 if weather == &"clear" else 0.5)
	sun.light_color = Color("bfd6ff").lerp(Color("fff3df"), daylight)
