extends "res://tests/case.gd"

const SessionState = preload("res://core/session.gd")

const Fake = preload("../launch.gd")
const Wire = preload("../speech/test_voice_actions.gd").AudioPeer
const ProcessTest = preload("test_transfer.gd")
const Service = preload("res://xr/entry/wivrn.gd")
const Card = preload("res://core/settings/graphics_card.gd")
const FakeHost = preload("../entry_service/test_wivrn.gd").FakeHost

class WiVRn extends Service:
	var requests := 0
	var cancelled := 0

	func begin() -> void:
		requests += 1
		progress.emit("Pair in WiVRn")

	func cancel() -> void:
		cancelled += 1


class App extends Fake.Launch:
	var service: WiVRn
	var quits := 0
	var stops := 0

	func _eligible() -> bool:
		return true

	func _new_service() -> Service:
		service = WiVRn.new()
		return service

	func _stop_host() -> int:
		stops += 1
		return -1

	func _finish() -> void:
		quits += 1

	func enter() -> void:
		var card := get_node("Graphics") as Card
		card.show()
		(card.find_child("EnterVR", true, false) as Button).pressed.emit()


var processes := ProcessTest.Processes.new()


func _launch(args: PackedStringArray, runtime := true) -> App:
	var scene := preload("res://main.tscn").instantiate()
	scene.set_script(App)
	var app := scene as App
	app.launch_args = args
	app.xr_path = app.requested_path(args)
	app.transfer = ProcessTest.Transfer.new(processes)
	app.connection = FakeHost.new()
	app.available = runtime
	(app.get_node("Graphics") as Card).refresh_rate = func() -> float: return 144.0
	(Engine.get_main_loop() as SceneTree).root.add_child(app)
	return app


func test_dashboard_focus_cancel_and_failed_launch_leave_one_retryable_desktop() -> void:
	var flat := _launch([])
	var session := flat._session
	var card := flat.get_node("Graphics") as Card
	var note := card.find_child("VRStatus", true, false) as Label
	flat.enter()
	var first := flat.service
	session.notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	session.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT)
	check(note.text == "Pair in WiVRn" and not first.cancelled, "pairing dashboard doesn't cancel Settings")
	first.connected.emit(ProcessTest.MANIFEST)
	check(flat.transfer.active, "handoff continues without desktop keyboard focus")
	session.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_IN)
	session.notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
	card.hide()
	check(not flat.transfer.active and processes.killed and not flat.quits, "closing Settings cancels candidate, not desktop")
	processes.alive = true
	flat.enter()
	check(flat.service == first and first.requests == 2, "retain WiVRn's in-flight dashboard across retry")
	flat.enter()
	check(flat.service.cancelled > 0, "Cancel while polling")
	flat.service.connected.emit(ProcessTest.MANIFEST)
	check(not flat.transfer.active, "late connection from cancelled service ignored")
	flat.enter()
	flat.service.failed.emit("Install WiVRn")
	check(note.text == "Install WiVRn", "show service error")
	flat.enter()
	processes.alive = false
	flat.service.connected.emit(ProcessTest.MANIFEST)
	check(not flat.transfer.active and note.text.contains("retry"), "spawn failure")
	flat.enter()
	processes.alive = true
	flat.service.connected.emit(ProcessTest.MANIFEST)
	var broken := _launch(processes.user_args(), false)
	check(not broken.starts and not broken._loader.rig, "failed XR startup doesn't become another flat host")
	broken.free()
	processes.alive = false
	flat._process(0)
	check(not flat.transfer.active and note.text.contains("retry"), "startup failure is retryable")
	check(flat.starts == 1 and flat.stops == 0 and flat.quits == 0, "no replacement host before ready")
	flat.free()


func test_disconnect_between_stereo_proof_and_first_host_frame_keeps_a_desktop() -> void:
	for committed: bool in [false, true]:
		processes = ProcessTest.Processes.new()
		var flat := _launch([])
		flat.enter()
		flat.service.connected.emit(ProcessTest.MANIFEST)
		var vr := _launch(processes.user_args())
		vr.desktop.rig.update_view(true, true)
		vr.draw_frame()
		if committed:
			flat._process(0)
		vr._lost()
		vr.stop_xr()
		if committed:
			check(flat.quits == 1 and vr.quits == 0 and vr.starts == 1, "the new owner must survive early session loss")
			check(processes.arguments.has("off") and vr.transfer.active, "return to the desktop renderer")
		else:
			flat._process(0)
			check(flat.quits == 0 and not flat.stops and vr.quits == 1, "keep original desktop if transfer wasn't committed")
		vr.free()
		flat.free()


func test_settings_to_live_lift_then_exit_and_repeat_with_runtime_loss() -> void:
	var root := (Engine.get_main_loop() as SceneTree).root
	var session := root.get_node("Session") as SessionState
	var old_world := session.comfort.world
	var old_cap := session.graphics.fps_limit
	var old_fps := Engine.max_fps
	var old_link := session.link
	var peer := Wire.new()
	peer.mirror = session.mirror
	session.link = peer
	session.comfort.world = "selva"
	session.graphics.fps_limit = 90
	processes = ProcessTest.Processes.new()
	var flat := _launch([])
	check(not root.use_xr and not flat.service and flat.starts == 1 and Engine.max_fps == 90, "ordinary play starts only desktop")
	for loss: bool in [false, true]:
		flat.enter()
		check(flat.service.requests == 1 and not flat.transfer.active, "wait for the saved PC connection")
		flat.service.connected.emit(ProcessTest.MANIFEST)
		var vr := _launch(processes.user_args())
		var rig := vr.desktop.rig
		check(root.use_xr and rig and vr.starts == 0 and Engine.max_fps == 0, "stereo before companion handoff")
		var slider := vr.find_child("FPSLimitSlider", true, false) as HSlider
		var changes: Array[float] = []
		slider.value_changed.connect(func(value: float) -> void: changes.append(value))
		slider.value = 45
		check(changes == [45.0] and Engine.max_fps == 0 and session.graphics.fps_limit == 90,
			"a real slider event cannot cap XR or change the desktop preference")
		check(vr._loader.current_world_id == &"meridian" and not vr.desktop.lift.done, "arrive inside Meridian lift")
		rig.update_view(true, true)
		vr.draw_frame(1)
		flat._process(0)
		check(flat.stops == 0 and flat.quits == 0, "a mono frame cannot retire desktop")
		vr.draw_frame()
		flat._process(0)
		check(flat.stops == 1 and flat.quits == 1, "stereo lift accepts ownership")
		flat.free()
		# Only the test shares a viewport: dismantling Desktop selects its own camera.
		rig.eye.make_current()
		vr._process(0)
		check(vr.starts == 1 and vr.lines.is_empty(), "host starts after transfer, not route readiness")
		peer.state = Wire.State.READY
		peer.host_state = "connected"
		session.mirror.apply({"type":"world.snapshot", "rev":session.mirror.rev + 1, "machines":{}, "agents":{}})
		vr.desktop.advance(3)
		vr.desktop.advance(2)
		vr.draw_frame()
		check(vr.lines == ["OVIS_VR_ROUTE ready"] and vr.desktop.lift.done, "live arrival drawn")
		if loss:
			# WiVRn can pause instead of ending OpenXR on a network disconnect.
			var host := vr.connection as FakeHost
			vr._check_connection(OpenXRInterface.SESSION_STATE_VISIBLE)
			check(host.queries.is_empty(), "the headset dashboard isn't a disconnect")
			vr._check_connection(OpenXRInterface.SESSION_STATE_SYNCHRONIZED)
			check(host.queries.size() == 1 and host.queries[0].ends_with("HeadsetConnected"), "check a paused stream without starting WiVRn")
			host.replies.append({"code":0, "out":"b true"})
			vr._check_connection(OpenXRInterface.SESSION_STATE_SYNCHRONIZED)
			check(not vr._stopping, "a sleeping headset still has a connection")
			host.now += 1500
			vr._check_connection(OpenXRInterface.SESSION_STATE_SYNCHRONIZED)
			host.replies.append({"code":0, "out":"b false"})
			vr._check_connection(OpenXRInterface.SESSION_STATE_SYNCHRONIZED)
			check(vr._stopping, "a wireless disconnect must not strand the wearer")
		else:
			rig.input_active = true
			vr.desktop.advance(0.016)
			rig.left.secondary = true
			vr.desktop.advance(0.016)
			rig.left.secondary = false
			vr.desktop.advance(0.016)
			var exit: Label3D
			for label: Label3D in rig.eye.find_children("*", "Label3D", true, false):
				if label.text == "Exit VR":
					exit = label
			check(exit != null, "Y opens Exit VR")
			rig.right.look_at(exit.global_position)
			rig.right.trigger = 1.0
			vr.desktop.advance(0.016)
		check(not rig.focused, "cancel controller input immediately")
		vr.stop_xr()
		check(not root.use_xr and Engine.max_fps == 90 and slider.value == 90 and vr.audio.speakers == "Desktop speakers", "restore frame budget and audio before return")
		check(processes.user_args().size() == 2 and not processes.arguments.has("mobile") and processes.arguments.has("off"), "no XR or diagnostic route on return")
		flat = _launch(processes.user_args())
		RenderingServer.frame_post_draw.emit()
		vr._process(0)
		check(vr.stops == 1 and vr.quits == 1 and flat.starts == 0, "one returning desktop")
		vr.free()
		flat._process(0)
		check(flat.starts == 1 and not flat.desktop.rig and flat._loader.current_world_id == &"selva", "normal desktop in saved world")
		check(session.comfort.world == "selva" and session.graphics.fps_limit == 90 and not flat.service, "no persistent VR preference or background service")
	flat.free()
	session.link = old_link
	session.comfort.world = old_world
	session.graphics.fps_limit = old_cap
	Engine.max_fps = old_fps
