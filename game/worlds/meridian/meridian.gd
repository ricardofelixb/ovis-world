extends Node3D

const District = preload("res://decor/district/district.gd")

@onready var district := $District as District


func _ready() -> void:
	set_time_weather(23.0, &"clear")


func set_time_weather(hour: float, weather: StringName) -> void:
	district.set_hour(hour)
	district.set_rain(1.0 if weather == &"rain" else 0.0)
