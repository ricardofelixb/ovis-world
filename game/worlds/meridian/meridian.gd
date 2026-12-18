extends Node3D

const Floor := preload("floor.gd")
const District = preload("res://decor/district/district.gd")

@onready var district := $District as District


# The loader validates and mounts before the world enters the tree.
func _init() -> void:
	for i in Floor.STATIONS.size():
		var address: Vector3 = Floor.STATIONS[i]
		var slot := Marker3D.new()
		slot.name = "desk_slot_reading_room" if i == 0 else "desk_slot_%02d" % (i + 1)
		slot.position = Vector3(address.x, 0, address.z)
		slot.rotation_degrees.y = address.y
		add_child(slot)


func _ready() -> void:
	for i in 3:
		var address := get_node("room_sign_%d/Address" % (i + 1)) as Label3D
		address.text = "%02d   —   %02d" % [i * 4 + 1, i * 4 + 4]
	# The reading bay has the original key light. Other pendants use a short,
	# shadowless pool; the desk lamps supply contact shadows up close.
	for station: Vector3 in Floor.STATIONS.slice(1):
		var light := $Lighting/Pendant.duplicate() as SpotLight3D
		light.position = Vector3(station.x, light.position.y, station.z)
		light.shadow_enabled = false
		light.light_energy = 5.0
		light.distance_fade_begin = 13.0
		$Lighting.add_child(light)
	set_time_weather(23.0, &"clear")


func set_time_weather(hour: float, weather: StringName) -> void:
	district.set_hour(hour)
	district.set_rain(1.0 if weather == &"rain" else 0.0)
