extends Node

const SessionState = preload("res://core/session.gd")


func _ready() -> void:
	var session := get_node("/root/Session") as SessionState
	session.start_desktop()
