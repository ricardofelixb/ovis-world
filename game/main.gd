extends Node

const Loader = preload("res://core/world_loader.gd")
const SessionState = preload("res://core/session.gd")


func _ready() -> void:
	var session := get_node("/root/Session") as SessionState
	session.start_desktop()
	var loader := $WorldLoader as Loader
	loader.world_ready.connect(_play)
	_play(loader.world)


func _play(room: Node3D) -> void:
	if not room or room.scene_file_path != "res://worlds/meridian/meridian.tscn":
		return
	var loader := $WorldLoader as Loader
	var binder: Node = loader.get("binder")
	var board: Node = binder.get("board") if binder else null
	var desktop := preload("res://core/interaction/desktop.gd").new()
	room.add_child(desktop)
	desktop.setup(room, loader.user, $Graphics as CanvasLayer, board)
