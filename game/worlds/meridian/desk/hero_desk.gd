class_name HeroDesk
extends Node3D

## Parent at desk_slot_reading_room (5.2, 0, -3.65), no rotation.
## The guest looks down -Z. The mascot faces +Z, home row 30 cm ahead.
const MONITOR_SURFACE := ^"monitor_surface"
const LAMP := ^"lamp"
const FLAG := ^"flag"
const NAMEPLATE := ^"nameplate"
const KEYBOARD := ^"keyboard"
const MUG := ^"mug"
const SEAT_MASCOT := ^"seat_mascot"
const SEAT_GUEST := ^"seat_guest"
const FOCUS_CAMERA := ^"focus_camera"

@onready var monitor_surface := get_node(MONITOR_SURFACE) as MeshInstance3D


static func mount(room: Node3D) -> Node3D:
	var slot := room.get_node("desk_slot_reading_room")
	var desk := (load("res://worlds/meridian/desk/hero_desk.tscn") as PackedScene).instantiate() as Node3D
	slot.add_child(desk)
	return desk


func _ready() -> void:
	var glass := monitor_surface.material_override as StandardMaterial3D
	glass.emission_texture = ($Terminal as SubViewport).get_texture()
	# Each moving part is authored with its origin on the matching socket.
	var sockets := {"SM_Shade": LAMP, "SM_Pennant": FLAG, "SM_Mug": MUG}
	for part in $Folio.get_children():
		var piece := String(part.name).get_slice("_LOD", 0)
		if sockets.has(piece):
			var socket: NodePath = sockets[piece]
			part.reparent(get_node(socket), false)
			(part as Node3D).transform = Transform3D.IDENTITY
