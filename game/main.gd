extends Node

const Loader = preload("res://core/world_loader.gd")
const SessionState = preload("res://core/session.gd")


func _ready() -> void:
	var session := get_node("/root/Session") as SessionState
	session.start_desktop()
	get_tree().auto_accept_quit = false
	get_tree().root.close_requested.connect(_close, CONNECT_ONE_SHOT)
	var loader := $WorldLoader as Loader
	loader.world_ready.connect(_play)
	_play(loader.world)


func _close() -> void:
	# Free the world while the mixer can still retire its playbacks. A stopped
	# player loses its reference immediately, but AudioServer keeps its own.
	var pending: Array[WeakRef] = []
	for player: AudioStreamPlayer3D in $WorldLoader.find_children("*", "AudioStreamPlayer3D", true, false):
		if player.has_stream_playback():
			pending.append(weakref(player.get_stream_playback()))
	for player: AudioStreamPlayer in $WorldLoader.find_children("*", "AudioStreamPlayer", true, false):
		if player.has_stream_playback():
			pending.append(weakref(player.get_stream_playback()))
	$WorldLoader.queue_free()
	# A stalled audio device must not trap the user in the app.
	var deadline := Time.get_ticks_msec() + 500
	while pending.any(func(p: WeakRef) -> bool: return p.get_ref() != null) and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	get_tree().quit()


func _play(room: Node3D) -> void:
	if not room or room.scene_file_path != "res://worlds/meridian/meridian.tscn":
		return
	var loader := $WorldLoader as Loader
	var desktop := preload("res://core/interaction/desktop.gd").new()
	room.add_child(desktop)
	desktop.setup(room, loader.user, $Graphics as CanvasLayer, loader.binder.board)
