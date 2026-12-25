extends Node

const Loader = preload("res://core/world_loader.gd")
const WorldContract = preload("res://core/world_contract.gd")
const SessionState = preload("res://core/session.gd")
const Speaker = preload("res://core/voice/speaker.gd")
const UiTheme = preload("res://core/ui/theme.gd")
const MIX_TIMEOUT_MS := 500
var _mix_deadline_usec := 0


func _ready() -> void:
	get_window().theme = UiTheme.make_theme()
	var session := get_node("/root/Session") as SessionState
	session.start_desktop()
	get_tree().auto_accept_quit = false
	get_tree().root.close_requested.connect(_close, CONNECT_ONE_SHOT)
	var loader := $WorldLoader as Loader
	loader.world_ready.connect(_play)
	_play(loader.world)


# A stopped player drops its reference immediately, but AudioServer keeps its
# own until the mixer retires it and the main thread collects it.
func _stop_audio() -> Array[WeakRef]:
	# Close and tree exit share one budget if a stalled mixer holds a reply.
	if not _mix_deadline_usec:
		_mix_deadline_usec = Time.get_ticks_usec() + MIX_TIMEOUT_MS * 1000
	var pending := Speaker.retiring_playbacks()
	for player: AudioStreamPlayer3D in find_children("*", "AudioStreamPlayer3D", true, false):
		if player.has_stream_playback():
			pending.append(weakref(player.get_stream_playback()))
			player.stop()
	for player: AudioStreamPlayer in find_children("*", "AudioStreamPlayer", true, false):
		if player.has_stream_playback():
			pending.append(weakref(player.get_stream_playback()))
			player.stop()
	return pending


func _close() -> void:
	var pending := _stop_audio()
	$WorldLoader.queue_free()
	while Time.get_ticks_usec() < _mix_deadline_usec and pending.any(func(p: WeakRef) -> bool: return p.get_ref() != null):
		await get_tree().process_frame
	get_tree().quit()


func _exit_tree() -> void:
	# Direct exits bypass close_requested. No more frames will run, so let the
	# audio thread mix the stops before AudioServer's final cleanup. The movie
	# writer mixes on the main thread instead and cannot advance here.
	if _stop_audio().is_empty() or not Engine.get_write_movie_path().is_empty():
		return
	var stopped := Time.get_ticks_usec()
	while Time.get_ticks_usec() < _mix_deadline_usec:
		var elapsed := Time.get_ticks_usec() - stopped
		if AudioServer.get_time_since_last_mix() * 1000000 < elapsed:
			break
		OS.delay_msec(1)


func _play(room: Node3D) -> void:
	if not room:
		return
	var profile := WorldContract.profile_of(room)
	if ($Graphics as CanvasLayer).has_method(&"set_world_name"):
		($Graphics as CanvasLayer).call(&"set_world_name", profile.display_name)
	if not WorldContract.is_playable(room):
		return
	var loader := $WorldLoader as Loader
	var desktop := preload("res://core/interaction/desktop.gd").new()
	room.add_child(desktop)
	desktop.setup(room, loader.user, $Graphics as CanvasLayer, loader.binder)
