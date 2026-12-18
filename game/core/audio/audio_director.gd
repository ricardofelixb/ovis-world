extends Node3D

const Contract = preload("res://core/world_contract.gd")
const SOUND_LAYER := 1 << 16


func _zone(anchor: Node3D, size: Vector3, send: float) -> void:
	var area := Area3D.new()
	area.collision_layer = SOUND_LAYER
	area.collision_mask = 0
	area.reverb_bus_enabled = true
	area.reverb_bus_name = &"Reflections"
	area.reverb_bus_amount = send
	add_child(area)
	area.global_position = anchor.global_position
	var volume := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	volume.shape = box
	area.add_child(volume)


func mount(room: Node3D) -> void:
	_zone(Contract.find_anchor(room, "sound_zone_lobby"), Vector3(4, 4, 6), 0.26)
	_zone(Contract.find_anchor(room, "sound_zone_board"), Vector3(22, 4, 6), 0.12)
	_zone(Contract.find_anchor(room, "sound_zone_niche"), Vector3(4, 4, 6), 0.19)
