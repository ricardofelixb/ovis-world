extends Node

const Loader = preload("res://core/world_loader.gd")
const WorldContract = preload("res://core/world_contract.gd")
const SessionState = preload("res://core/session.gd")
const Speaker = preload("res://core/voice/speaker.gd")
const UiTheme = preload("res://core/ui/theme.gd")
const Rig = preload("res://xr/rig.gd")
const Desktop = preload("res://core/interaction/desktop.gd")
const MIX_TIMEOUT_MS := 500

var xr_path := requested_path(OS.get_cmdline_user_args())
var desktop: Desktop
var _xr: OpenXRInterface
var _vsync: DisplayServer.VSyncMode
var _canvas_mask: int
var _state := OpenXRInterface.SESSION_STATE_UNKNOWN
var _stopping := false
var _session: SessionState
var _loader: Loader
var _mix_deadline_usec := 0


static func requested_path(args: PackedStringArray) -> String:
	var index := args.find("--vr-path")
	if index >= 0 and index + 1 < args.size() and args[index + 1] in ["vr-desk", "vr-arrival"]:
		return args[index + 1]
	return ""


# The engine consumes --xr-mode on before loading scenes. It enables multiview
# shaders and starts OpenXR; never probe or initialize a runtime on flat launch.
func _open_xr() -> bool:
	_xr = XRServer.find_interface("OpenXR") as OpenXRInterface
	return OS.get_name() == "Linux" and RenderingServer.get_current_rendering_method() == "mobile" \
		and _xr and _xr.is_initialized() and _xr.interface_is_primary and _xr.get_view_count() == 2


func _enter_tree() -> void:
	_loader = $WorldLoader as Loader
	_session = get_node("/root/Session") as SessionState
	if xr_path.is_empty() or not _open_xr():
		return
	var view := get_viewport()
	view.use_xr = true
	if not view.use_xr:
		return
	_vsync = DisplayServer.window_get_vsync_mode()
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	_canvas_mask = view.canvas_cull_mask
	view.canvas_cull_mask = 0
	_session.graphics.stereo = true
	_loader.rig = Rig.new()
	_loader.rig.interactive = xr_path == "vr-arrival"
	_loader.rig.seated = xr_path == "vr-desk"
	_session.input_focus_changed.connect(_focus_changed)
	if _xr:
		_xr.session_stopping.connect(_lost)
		_xr.session_loss_pending.connect(_lost)
		_xr.instance_exiting.connect(_lost)
		_xr.session_visible.connect(_focus_changed.bind(false))
		_xr.session_synchronized.connect(_focus_changed.bind(false))


func _start_host(session: SessionState) -> void:
	session.start_desktop()


class InputGuard extends Node:
	func _input(_event: InputEvent) -> void:
		get_viewport().set_input_as_handled()


func _ready() -> void:
	get_window().theme = UiTheme.make_theme()
	if xr_path != "vr-desk":
		_start_host(_session)
	get_tree().auto_accept_quit = false
	get_tree().root.close_requested.connect(_close, CONNECT_ONE_SHOT)
	_loader.world_ready.connect(_play)
	_play(_loader.world)
	set_process(_loader.rig != null)
	if _loader.rig:
		# Last input recipient in tree order runs first; don't feed flat UI or shortcuts.
		var guard := InputGuard.new()
		_loader.rig.tree_exiting.connect(guard.queue_free)
		add_child(guard)
	elif not xr_path.is_empty():
		_release_interface()
		_fallback("OpenXR unavailable. Check the Linux runtime and Mobile renderer.")


func _process(_delta: float) -> void:
	if _stopping or not _xr:
		return
	if not get_viewport().use_xr or not _xr.is_initialized() or not _xr.interface_is_primary:
		_lost()
		return
	var state := _xr.get_session_state()
	if state != _state:
		_state = state
		print("OpenXR renderer=%s session=%s refresh=%s Hz per-eye=%s MSAA=4x" % [
			RenderingServer.get_current_rendering_method(), state,
			_xr.display_refresh_rate, _xr.get_render_target_size()])
	if state in [OpenXRInterface.SESSION_STATE_STOPPING, OpenXRInterface.SESSION_STATE_LOSS_PENDING, OpenXRInterface.SESSION_STATE_EXITING]:
		_lost()
		return
	var focused := state == OpenXRInterface.SESSION_STATE_FOCUSED
	var head := XRServer.get_tracker(&"head") as XRPositionalTracker
	var pose := head.get_pose(&"default") if head else null
	var valid := pose and pose.has_tracking_data and pose.tracking_confidence == XRPose.XR_TRACKING_CONFIDENCE_HIGH
	_loader.rig.update_view(valid and (focused or state == OpenXRInterface.SESSION_STATE_VISIBLE), focused and _session.has_input_focus)


func _focus_changed(active: bool) -> void:
	if not active and is_instance_valid(_loader) and _loader.rig:
		_loader.rig.update_view(_loader.rig.tracking, false)


func _lost() -> void:
	if _stopping or not _loader.rig:
		return
	_stopping = true
	_loader.rig.update_view(false, false)
	# Do not uninitialize the interface inside its event loop.
	stop_xr.call_deferred()


func _release_interface() -> void:
	if _xr and _xr.is_initialized():
		_xr.interface_is_primary = false
		_xr.uninitialize()
	_xr = null


func _release_view() -> void:
	set_process(false)
	get_viewport().use_xr = false
	get_viewport().canvas_cull_mask = _canvas_mask
	DisplayServer.window_set_vsync_mode(_vsync)
	_session.graphics.stereo = false
	_session.input_focus_changed.disconnect(_focus_changed)
	_release_interface()


func stop_xr() -> void:
	if not is_instance_valid(_loader) or not _loader.rig:
		return
	_stopping = true
	_loader.rig.update_view(false, false)
	_session.depart()
	_session.terminal_view.clear()
	_release_view()
	# Godot 4.8 clears the texture override but leaves the XR target size in place.
	get_window().set_content_scale_size(get_window().content_scale_size)
	_loader.restore_desktop()
	_session.graphics.apply(get_viewport(), get_viewport().find_world_3d().environment)
	_fallback("OpenXR session ended.")


func _fallback(reason: String) -> void:
	var layer := CanvasLayer.new()
	layer.layer = 100
	add_child(layer)
	var label := Label.new()
	label.text = reason + (" Offline desktop." if xr_path == "vr-desk" else " Desktop controls restored.")
	label.position = Vector2(24, 24)
	label.add_theme_constant_override("outline_size", 6)
	layer.add_child(label)
	get_tree().create_timer(10).timeout.connect(layer.queue_free)
	print(label.text)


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
	if _loader.rig:
		_stopping = true
		_loader.rig.update_view(false, false)
		_release_view()
	var pending := _stop_audio()
	$WorldLoader.queue_free()
	while Time.get_ticks_usec() < _mix_deadline_usec and pending.any(func(p: WeakRef) -> bool: return p.get_ref() != null):
		await get_tree().process_frame
	get_tree().quit()


func _exit_tree() -> void:
	if _session and _session.graphics.stereo:
		_release_view()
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
	if _loader.rig and xr_path == "vr-desk":
		preload("res://xr/desk_fixture.gd").mount(_loader.user, _loader.binder.stations[0], _session)
		return
	desktop = Desktop.new()
	room.add_child(desktop)
	desktop.setup(room, _loader.user, $Graphics as CanvasLayer, _loader.binder, _loader.rig)
