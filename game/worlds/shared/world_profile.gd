extends RefCounted

const FloorPlan = preload("floor_plan.gd")

var id: StringName = &""
var display_name: String = "Ovis World"
var playable: bool = false
var floor_plan: FloorPlan = null
var desk_scene: PackedScene = null
var rack_position: Vector3 = Vector3(0, 0, 0.44)
var rack_scale: Vector3 = Vector3(0.38, 0.8, 1.0)
var board_position: Vector3 = Vector3(0, 0, 0.10)
var board_approach: Vector3 = Vector3(0, 0, -1.55)
var settings_sign_position: Vector3 = Vector3(-1.7, 1.46, 5.32)
var settings_sign_rotation_y: float = PI
var settings_approach: Vector3 = Vector3(-0.86, 0, 4.25)
var lift_chime_position: Vector3 = Vector3(0, 1.7, 5.48)
var room_names: PackedStringArray = PackedStringArray()
var sound_zones: Array[Dictionary] = []
