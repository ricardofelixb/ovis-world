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
	monitor_surface.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var bulb := get_node_or_null("lamp/Bulb") as SpotLight3D
	if bulb:
		bulb.shadow_caster_mask = 3
		bulb.distance_fade_enabled = true
		bulb.distance_fade_begin = 12.0
		bulb.distance_fade_shadow = 8.0
		bulb.distance_fade_length = 4.0
	# Each moving part is authored with its origin on the matching socket.
	var sockets := {"SM_Shade": LAMP, "SM_Pennant": FLAG, "SM_Mug": MUG}
	var lod_pieces: Dictionary[String, Array] = {}
	for part in $Folio.get_children():
		var name_str := String(part.name)
		var piece := name_str.get_slice("_LOD", 0)
		if part is MeshInstance3D:
			if not lod_pieces.has(piece):
				lod_pieces[piece] = []
			lod_pieces[piece].append(part)
		if sockets.has(piece):
			var socket: NodePath = sockets[piece]
			part.reparent(get_node(socket), false)
			(part as Node3D).transform = Transform3D.IDENTITY
	# Only one LOD per desk piece casts shadows; duplicate LODs multiply shadow draw calls.
	for piece: String in lod_pieces:
		var group: Array = lod_pieces[piece]
		if group.size() <= 1:
			continue
		var caster: MeshInstance3D = null
		for item: MeshInstance3D in group:
			if String(item.name).ends_with("_LOD2"):
				caster = item
		if not caster:
			var first: MeshInstance3D = group[0]
			caster = first
		for item: MeshInstance3D in group:
			item.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if item == caster else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
