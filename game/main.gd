extends Node

const Loader = preload("res://core/world_loader.gd")
const WorldContract = preload("res://core/world_contract.gd")
const SessionState = preload("res://core/session.gd")
const Speaker = preload("res://core/voice/speaker.gd")
const UiTheme = preload("res://core/ui/theme.gd")
const Rig = preload("res://xr/rig.gd")
const HeadsetAudio = preload("res://xr/headset_audio.gd")
const Desktop = preload("res://core/interaction/desktop.gd")
const Card = preload("res://core/settings/graphics_card.gd")
const WiVRnService = preload("res://xr/entry/wivrn.gd")
const Transfer = preload("res://xr/entry/transfer.gd")
const MIX_TIMEOUT_MS := 500

var launch_args := OS.get_cmdline_user_args()
var xr_path := requested_path(launch_args)
var transfer := Transfer.new()
var connection := preload("res://xr/entry/wivrn_host.gd").new()
var _checking := false
var _next_check := 0
var _service: WiVRnService
var _automatic := false
var _closing := false
var _card: Card
var desktop: Desktop
var _xr: OpenXRInterface
var _vsync: DisplayServer.VSyncMode
var _canvas_mask: int
var _state := OpenXRInterface.SESSION_STATE_UNKNOWN
var _stopping := false
var _route_ready := false
var _stereo_draw: StereoDraw
var _interrupted := false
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
	if _automatic:
		# The loader already selected the runtime. Don't forward it to the
		# companion, voice helpers or the next desktop.
		OS.unset_environment(Transfer.RUNTIME)
	_xr = XRServer.find_interface("OpenXR") as OpenXRInterface
	return OS.get_name() == "Linux" and RenderingServer.get_current_rendering_method() == "mobile" \
		and _xr and _xr.is_initialized() and _xr.interface_is_primary and _xr.get_view_count() == 2


func _enter_tree() -> void:
	_loader = $WorldLoader as Loader
	_card = $Graphics as Card
	_session = get_node("/root/Session") as SessionState
	_automatic = launch_args.has("--handoff")
	if _automatic and not transfer.receive(launch_args):
		return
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


func _stop_host() -> int:
	return _session.stop_desktop()


func _eligible() -> bool:
	return OS.get_name() == "Linux" and OS.has_feature("x86_64") and DisplayServer.get_name() != "headless"


func _new_service() -> WiVRnService:
	return WiVRnService.new()


func _enable_entry() -> void:
	if not _eligible():
		return
	_card.set_vr_available(true)
	_card.vr_requested.connect(_request_vr)
	_card.vr_cancelled.connect(_cancel_vr)


func _request_vr() -> void:
	if transfer.active or _closing or (_service and _service.connected.is_connected(_connected)):
		return
	# The service remembers a dashboard still starting after cancellation.
	if not _service:
		_service = _new_service()
		add_child(_service)
	_service.progress.connect(_card.set_vr_status.bind(true))
	_service.failed.connect(_entry_failed)
	_service.connected.connect(_connected)
	_service.begin()


func _clear_service() -> void:
	if not _service or not _service.connected.is_connected(_connected):
		return
	_service.progress.disconnect(_card.set_vr_status.bind(true))
	_service.failed.disconnect(_entry_failed)
	_service.connected.disconnect(_connected)
	_service.cancel()


func _entry_failed(message: String) -> void:
	_clear_service()
	_card.set_vr_status(message, false)


func _connected(manifest: String) -> void:
	_clear_service()
	if manifest.is_empty() or not transfer.launch(manifest):
		_entry_failed("Couldn't start VR. Check WiVRn and retry.")
		return
	_card.set_vr_status("Starting VR. Put on your headset.", true)
	set_process(true)


func _cancel_vr() -> void:
	_clear_service()
	if transfer.active:
		transfer.cancel()
		set_process(false)
		if transfer.host_retired:
			_start_host(_session)


class InputGuard extends Node:
	func _input(_event: InputEvent) -> void:
		get_viewport().set_input_as_handled()


func _ready() -> void:
	get_window().theme = UiTheme.make_theme()
	get_tree().auto_accept_quit = false
	get_tree().root.close_requested.connect(_close, CONNECT_ONE_SHOT)
	if _automatic and (not transfer.receiving or (not xr_path.is_empty() and not _loader.rig)):
		_finish.call_deferred()
		return
	if not _automatic and xr_path != "vr-desk":
		_start_host(_session)
	_loader.world_ready.connect(_play)
	_play(_loader.world)
	set_process(_loader.rig != null or transfer.active)
	if _loader.rig:
		_card.refresh_vr_fps()
		if transfer.receiving:
			# Keep the cab closed until this process owns the live connection.
			desktop.set_physics_process(false)
		# Last input recipient in tree order runs first; don't feed flat UI or shortcuts.
		var guard := InputGuard.new()
		_loader.rig.tree_exiting.connect(guard.queue_free)
		add_child(guard)
		RenderingServer.frame_pre_draw.connect(_watch_route)
		RenderingServer.frame_post_draw.connect(_route_frame)
	elif not xr_path.is_empty():
		_interrupt_route()
		_release_interface()
		_fallback("OpenXR unavailable. Check the Linux runtime and Mobile renderer.")
	elif transfer.receiving:
		RenderingServer.frame_post_draw.connect(transfer.ready, CONNECT_ONE_SHOT)
	else:
		_enable_entry()


func _finish() -> void:
	_close()


func _process(_delta: float) -> void:
	if transfer.active:
		match transfer.poll(_stop_host):
			Transfer.Result.QUIT:
				_finish()
				return
			Transfer.Result.START:
				_start_host(_session)
				if _loader.rig:
					desktop.set_physics_process(true)
				else:
					_enable_entry()
					set_process(false)
			Transfer.Result.FAILED:
				if transfer.host_retired:
					_start_host(_session)
				set_process(false)
				if _stopping:
					_return_failed()
				else:
					_entry_failed("VR didn't start. Check WiVRn and retry.")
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
	if _automatic and not transfer.receiving:
		_check_connection(state)
		if _stopping:
			return
	var focused := state == OpenXRInterface.SESSION_STATE_FOCUSED
	var head := XRServer.get_tracker(&"head") as XRPositionalTracker
	var pose := head.get_pose(&"default") if head else null
	var valid := pose and pose.has_tracking_data and pose.tracking_confidence == XRPose.XR_TRACKING_CONFIDENCE_HIGH
	_loader.rig.update_view(valid and (focused or state == OpenXRInterface.SESSION_STATE_VISIBLE), focused and _session.has_input_focus)
	if _route_ready and not _loader.rig.focused:
		_interrupt_route()


# WiVRn can keep OpenXR alive in SYNCHRONIZED while waiting for the client
# to reconnect. Don't mistake a system overlay or a sleeping headset for loss.
func _check_connection(state: int) -> void:
	if state != OpenXRInterface.SESSION_STATE_SYNCHRONIZED:
		if _checking:
			connection.cancel()
			_checking = false
		return
	if not _checking:
		if connection.ticks() < _next_check:
			return
		connection.query("busctl", WiVRnService.BUS_ARGS + ["get-property", WiVRnService.BUS,
			"/io/github/wivrn/Server", WiVRnService.BUS, "HeadsetConnected"])
		_checking = true
	var result := connection.poll()
	if not result.is_empty():
		_checking = false
		_next_check = connection.ticks() + 1000
		if result.code != 0 or result.out != "b true":
			_lost()


func _route_marker(line: String) -> void:
	print(line)


func _interrupt_route() -> void:
	if not _interrupted:
		_interrupted = true
		_route_marker("OVIS_VR_ROUTE interrupted")


# OpenXR may skip this viewport even when frame_post_draw fires. Only the
# tracked camera can report a stereo pass, without touching nodes on the render thread.
class StereoDraw extends CompositorEffect:
	var rendered := Semaphore.new()

	func _init() -> void:
		effect_callback_type = EFFECT_CALLBACK_TYPE_POST_TRANSPARENT

	func _render_callback(_stage: int, data: RenderData) -> void:
		record(data.get_render_scene_data().get_view_count())

	func record(views: int) -> void:
		if views == 2:
			rendered.post()


func _route_visible() -> bool:
	var rig := _loader.rig
	if not get_viewport().use_xr or not rig.focused or not rig.eye.is_current():
		return false
	# While transferring, verify the tracked stereo pass behind the lift's
	# initial fade. Only a live, uncovered office can mark the route ready.
	if transfer.receiving:
		return true
	if rig.cover.visible and not _route_ready:
		return false
	# The door timeout can open onto an empty office before the first snapshot.
	if xr_path == "vr-arrival":
		return desktop.lift.done and _session.has_live_snapshot() \
			and _session.link.host_state == "connected" and not _loader.binder.stale
	return _session.terminal_view.row_count() > 0


func _watch_route() -> void:
	if _stopping or _interrupted or _route_ready or _stereo_draw or transfer.presented:
		return
	if not _route_visible():
		return
	_stereo_draw = StereoDraw.new()
	var compositor := Compositor.new()
	compositor.compositor_effects = [_stereo_draw]
	_loader.rig.eye.compositor = compositor


func _route_frame() -> void:
	if _interrupted or _stopping:
		return
	if _route_ready and not _route_visible():
		_interrupt_route()
	if not _stereo_draw:
		return
	if _route_visible():
		if not _stereo_draw.rendered.try_wait():
			return
		if transfer.receiving:
			transfer.ready()
		else:
			_route_ready = true
			_route_marker("OVIS_VR_ROUTE ready")
	_loader.rig.eye.compositor = null
	_stereo_draw = null


func _focus_changed(active: bool) -> void:
	if not active and is_instance_valid(_loader) and _loader.rig:
		_loader.rig.update_view(_loader.rig.tracking, false)
		if _route_ready:
			_interrupt_route()


func _lost() -> void:
	if _stopping or not _loader.rig:
		return
	_stopping = true
	_interrupt_route()
	_loader.rig.update_view(false, false)
	# Do not uninitialize the interface inside its event loop.
	stop_xr.call_deferred()


func _release_interface() -> void:
	if _xr and _xr.is_initialized():
		_xr.interface_is_primary = false
		_xr.uninitialize()
	_xr = null


func _release_view() -> void:
	connection.cancel()
	# A normal window close completes the untimed fixture, not a timed arrival.
	if not _route_ready or xr_path != "vr-desk":
		_interrupt_route()
	RenderingServer.frame_pre_draw.disconnect(_watch_route)
	RenderingServer.frame_post_draw.disconnect(_route_frame)
	_stereo_draw = null
	set_process(false)
	get_viewport().use_xr = false
	get_viewport().canvas_cull_mask = _canvas_mask
	DisplayServer.window_set_vsync_mode(_vsync)
	_session.graphics.stereo = false
	if _card.is_inside_tree():
		_card.refresh_vr_fps()
	_session.input_focus_changed.disconnect(_focus_changed)
	_release_interface()


func stop_xr() -> void:
	if not is_instance_valid(_loader) or not _loader.rig:
		return
	_stopping = true
	_interrupt_route()
	_loader.rig.update_view(false, false)
	_session.depart()
	_session.terminal_view.clear()
	_release_view()
	# Godot 4.8 clears the texture override but leaves the XR target size in place.
	get_window().set_content_scale_size(get_window().content_scale_size)
	_loader.restore_desktop()
	_session.graphics.apply(get_viewport(), get_viewport().find_world_3d().environment)
	if not _automatic:
		_fallback("OpenXR session ended.")
		return
	if transfer.receiving:
		if transfer.withdraw() == Transfer.Result.QUIT:
			_finish()
			return
		_start_host(_session)
	if transfer.launch(""):
		set_process(true)
	else:
		_return_failed()


func _return_failed() -> void:
	_stopping = false
	_automatic = false
	xr_path = ""
	_enable_entry()
	_fallback("Couldn't restart the desktop renderer.")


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
	if _closing:
		return
	_closing = true
	_clear_service()
	transfer.cancel()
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
	transfer.cancel()
	if RenderingServer.frame_pre_draw.is_connected(_watch_route):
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


func _headset_devices() -> HeadsetAudio.Devices:
	return HeadsetAudio.Devices.new()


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
	if _loader.rig:
		var office := preload("res://xr/office.gd").new()
		office.exit_requested.connect(_lost)
		desktop.add_child(office)
		office.setup(desktop, _session, _loader.rig, _headset_devices())
