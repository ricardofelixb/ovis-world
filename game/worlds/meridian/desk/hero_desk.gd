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
