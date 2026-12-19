extends Node3D

const Floor := preload("floor.gd")
const District = preload("res://decor/district/district.gd")

@onready var district := $District as District
var _slots: Array[Marker3D] = []


# The loader validates and mounts before the world enters the tree.
func _init() -> void:
	for i in Floor.STATIONS.size():
		var address: Vector3 = Floor.STATIONS[i]
		var slot := Marker3D.new()
		slot.name = "desk_slot_reading_room" if i == 0 else "desk_slot_%02d" % (i + 1)
		slot.position = Vector3(address.x, 0, address.z)
		slot.rotation_degrees.y = address.y
		add_child(slot)
		_slots.append(slot)


func _ready() -> void:
	# The reading bay has the original key light. Other pendants use a short,
	# shadowless pool; the desk lamps supply contact shadows up close.
	var key := $Lighting/Pendant as SpotLight3D
	for i in Floor.STATIONS.size():
		var station: Vector3 = Floor.STATIONS[i]
		var light := key
		if i > 0:
			light = key.duplicate() as SpotLight3D
			light.position = Vector3(station.x, key.position.y, station.z)
			light.shadow_enabled = false
			light.light_cull_mask = 3
			light.light_energy = 5.0
			light.distance_fade_begin = 13.0
			$Lighting.add_child(light)
		# Align the status halo with the bar fixture tiled at this station.
		light.rotation_degrees.y = station.y
		_slots[i].set_meta(&"pendant", light)
	set_time_weather(23.0, &"clear")


func set_time_weather(hour: float, weather: StringName) -> void:
	district.set_hour(hour)
	district.set_rain(1.0 if weather == &"rain" else 0.0)
