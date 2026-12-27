extends "res://tests/case.gd"

const Actions = preload("res://xr/speech/voice_actions.gd")
const Voice = preload("res://core/interaction/gaze_voice.gd")
const Desk = preload("res://core/terminal/desk_input.gd")
const Peer = preload("res://tests/cards/test_desk.gd").Peer
const Room = preload("res://worlds/meridian/meridian.tscn")

class AudioPeer extends Peer:
	var bytes := 0
	var last_wav := PackedByteArray()

	func clip(id: int, wav: PackedByteArray) -> void:
		bytes = wav.size()
		last_wav = wav
		super(id, wav)

class Simulated extends Actions:
	var driver := "Dummy"
	var input := "wivrn.source"
	var output := "wivrn.sink"
	var now := 0

	func audio_driver() -> String:
		return driver

	func output_device() -> String:
		return output

	func input_device() -> String:
		return input

	func now_ms() -> int:
		return now

var session := Voice.SessionState.new()
var peer := AudioPeer.new()
var binder := Voice.Binder.new()
var gaze := Voice.new()
var desk := Desk.new()
var actions: Simulated
var frame := Actions.Frame.new()


func _mount() -> void:
	var room := Room.instantiate() as Node3D
	(Engine.get_main_loop() as SceneTree).root.add_child(session)
	session.add_child(room)
	session.link = peer
	peer.state = Peer.State.READY
	peer.host_state = "connected"
	peer.voices.state = "installed"
	room.add_child(binder)
	binder.mount(session, room, "")
	session.mirror.apply({"type":"world.snapshot", "rev":1,
		"machines":{"m":{"name":"Sky", "state":"connected", "freshness":"live", "drive":true, "speech":true}},
		"agents":{"a":{"key":"a", "label":"Alba", "machineId":"m", "workspaceId":"w", "terminalId":"t",
			"paneId":"p", "agentKind":"pi", "freshness":"live", "previewStamp":"one", "target":{"binding":"session"},
			"capabilities":{"dictate":true, "speak":true}}}})
	session.add_child(gaze)
	gaze.setup(session, binder)
	gaze.mic.stream = null
	session.add_child(desk)
	desk.setup(session)
	desk.mic.stream = null
	actions = Simulated.new(session, gaze, desk)
	frame.target = "a"
	frame.focused = true
	frame.tracked = true
	frame.indicator_visible = true
	frame.mic_permitted = true
	actions.update(frame)
	peer.frames.clear()


func _hold() -> void:
	frame.talk = true
	actions.update(frame)
	var samples := PackedVector2Array()
	samples.resize(4000)
	samples.fill(Vector2.ONE)
	var mic := desk.mic if frame.seated else gaze.mic
	mic.feed(samples, 16000)


func _release() -> void:
	frame.talk = false
	actions.update(frame)


func test_hold_keeps_one_local_clip_until_cancel_or_expiry() -> void:
	_mount()
	_hold()
	check(actions.mic_active and gaze.mic.recording and actions.recipient == "Alba", "hold records for the displayed recipient")
	_release()
	check(not gaze.mic.recording and actions.confirmation == Actions.Confirmation.SEND, "release stops without sending")
	check(actions.can_cancel and actions.can_send and actions.recipient == "Alba", "show a named choice")
	_hold()
	check(not gaze.mic.recording and actions.can_send, "a second hold cannot replace a pending clip")
	_release()
	frame.cancel = true
	actions.update(frame)
	check(not actions.can_cancel and not actions.can_send, "cancel discards the pending clip")
	frame.cancel = false
	actions.update(frame)
	_hold()
	_release()
	actions.now += Actions.PENDING_MS
	actions.update(frame)
	check(not actions.can_send and "expired" in actions.status, "a pending clip expires without input")
	check(peer.frames.is_empty() and peer.clips.is_empty(), "no network activity before confirmation")
	session.free()


func _send() -> void:
	frame.pointing = Actions.Confirmation.SEND
	frame.trigger = true
	actions.update(frame)


func test_only_a_fresh_send_transfers_the_named_clip_once() -> void:
	_mount()
	_hold()
	_send()
	_release()
	_send()
	check(peer.frames.is_empty() and peer.clips.is_empty(), "held trigger does not confirm on release")
	frame.trigger = false
	actions.update(frame)
	frame.pointing = Actions.Confirmation.NONE
	frame.trigger = true
	actions.update(frame)
	_send()
	check(peer.clips.is_empty(), "dragging onto Send is not a press")
	frame.trigger = false
	actions.update(frame)
	_send()
	_send()
	frame.trigger = false
	actions.update(frame)
	_send()
	check(peer.frames.size() == 1 and str(peer.frames[0].type) == "talk.begin" and str(peer.frames[0].agent_key) == "a"
		and str(peer.frames[0].stamp) == "one" and peer.clips == [peer.frames[0].clip_id] and peer.bytes == 8044, "one named take followed by one WAV")
	check(not actions.can_send and not gaze.local_take(), "confirmation consumed")
	session.free()


func test_interruption_discards_capture_and_prevents_confirmation() -> void:
	_mount()
	for cause: String in ["focused", "tracked", "indicator_visible", "mic_permitted", "cancel", "glyph", "application", "route", "target", "stamp", "drive", "actor", "setup", "hidden", "prompt", "rename", "disconnect", "lounge"]:
		_hold()
		check(gaze.mic.recording, "began before " + cause)
		var station := binder.stations[binder.seating.location("a").y - 1]
		var actor := station.cues.actor
		if cause in ["target", "stamp", "drive", "actor", "setup", "hidden", "prompt", "rename", "disconnect", "lounge"]:
			_release()
		match cause:
			"cancel": frame.cancel = true
			"glyph", "hidden": gaze.hide()
			"prompt": session.mirror.agents.a.pendingPrompt = true
			"rename": session.mirror.agents.a.label = "Bea"
			"disconnect": peer.host_state = "reconnecting"
			"application": session.notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
			"route": actions.input = "Default"
			"target": frame.target = "b"
			"stamp": session.mirror.agents.a.previewStamp = "two"
			"drive": session.mirror.machines.m.drive = false
			"actor": station.cues.actor = null
			"setup": peer.voices.state = "absent"
			"lounge":
				session.reduced_motion = true
				binder.prepare_lounge()
				check(binder.move_lead("a", Voice.Binder.Seating.DESKS + 1, RID()), "move to the laptop")
			_: frame.set(cause, false)
		_send()
		check(peer.clips.is_empty() and not actions.can_send and not gaze.local_take() and not gaze.mic.recording and gaze.mic.samples == 0, "discard on " + cause)
		if cause == "actor":
			station.cues.actor = actor
		session.mirror.agents.a.previewStamp = "one"
		session.mirror.agents.a.pendingPrompt = false
		session.mirror.agents.a.label = "Alba"
		peer.host_state = "connected"
		session.mirror.machines.m.drive = true
		peer.voices.state = "installed"
		session.notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
		gaze.show()
		frame.target = "a"
		frame.cancel = false
		frame.mic_permitted = true
		frame.indicator_visible = true
		frame.focused = true
		frame.tracked = true
		actions.input = "wivrn.source"
		frame.talk = true
		actions.update(frame)
		check(not gaze.mic.recording, "returning with A held does not start recording")
		frame.trigger = false
		_release()
	for sent: Dictionary in peer.frames:
		check(str(sent.type) == "prs.watch", "only workspace watches may change on blur and seat moves")
	check(peer.clips.is_empty(), "no remote take, even on a simultaneous Send")
	session.free()


func test_denied_or_unknown_microphone_never_records() -> void:
	_mount()
	frame.mic_permitted = false
	_hold()
	check(not actions.mic_active and "permission" in actions.status, "permission required before capture")
	frame.mic_permitted = true
	_release()
	for device: String in ["Default", "Webcam", "Monitor of WiVRn", ""]:
		actions.input = device
		_hold()
		check(not gaze.mic.recording and "WiVRn" in actions.status, "refuse ambiguous input: " + device)
		_release()
	check(peer.frames.is_empty() and peer.clips.is_empty(), "permission failure stays local")
	session.free()


func test_pulseaudio_cannot_prove_the_selected_microphone() -> void:
	_mount()
	actions.driver = "PulseAudio"
	# Godot 4.8 passes the output name to pa_stream_connect_record. Default
	# can therefore open the PC mic without changing the reported input.
	var opened: Array[String] = []
	const Mic = preload("res://core/voice/mic.gd")
	for mic: Mic in [gaze.mic, desk.mic]:
		mic.tick.connect(func() -> void:
			if mic.recording:
				opened.append("PC mic" if actions.output == "Default" else actions.output))
	for mode: String in ["roaming", "muted", "seated"]:
		if mode == "seated":
			_seat()
		session.comfort.values.voice = 0 if mode == "muted" else 100
		actions.output = "wivrn.sink" if mode == "roaming" else "Default"
		_hold()
		check(actions.input == "wivrn.source" and opened.is_empty() and "PulseAudio" in actions.status,
			"refuse before opening an unverified route: %s, opened %s" % [mode, opened])
		_release()
		check(not actions.can_send and peer.frames.is_empty() and peer.clips.is_empty(), "no transfer on " + mode)
		actions.cancel()
		actions.update(frame)
	session.free()


# Only the two pipes are faked. Each shell waits on stdin so the test also
# exercises nonblocking reads and termination of otherwise live children.
class FakePipeWire:
	const GRAPH := '[{"id":7,"type":"PipeWire:Interface:Node","info":{"state":"running","props":{"node.name":"wivrn.source","media.class":"Audio/Source","object.serial":1234}}},{"id":8,"type":"PipeWire:Interface:Node","info":{"state":"running","props":{"node.name":"wivrn.sink","media.class":"Audio/Sink","object.serial":5678}}}]'
	const NO_PROCESS_LATENCY := "[E][21:53:29.484208] default      | [       pw-dump.c: 1509 on_core_error()] error id:33 seq:117 res:-2 (No such file or directory): enum params id:16 (Spa:Enum:ParamId:ProcessLatency) failed\n"
	var monitor_stderr := ""
	var recorder_stderr := ""
	var graph := GRAPH
	var recorder := "printf '%s' \"$1\"; read -r stop"
	var commands: Array[PackedStringArray] = []
	var pids: Array[int] = []
	var monitor_pipe: FileAccess
	var recorder_pipe: FileAccess

	func launch(path: String, args: PackedStringArray, blocking: bool) -> Dictionary:
		if blocking:
			return {}
		var invocation := PackedStringArray([path]) + args
		commands.append(invocation)
		var monitor := "/usr/bin/pw-dump" in invocation
		var watch := "printf '%s\\n' \"$1\"; read -r change; printf '%s\\n' \"$change\"; read -r stop"
		var report := "printf '%s' \"$2\" >&2; "
		var command := ["-c", report + watch, "monitor", graph, monitor_stderr] if monitor else ["-c", report + recorder, "recorder", "Az".repeat(4000), recorder_stderr]
		var child := OS.execute_with_pipe("/bin/sh", command, false)
		pids.append(child.pid)
		if monitor:
			monitor_pipe = child.stdio
		else:
			recorder_pipe = child.stdio
		return child

	func stopped() -> bool:
		return not pids.any(func(pid: int) -> bool: return DirAccess.dir_exists_absolute("/proc/%d" % pid))


func _wait_for_pcm() -> void:
	var mic := desk.mic if frame.seated else gaze.mic
	for i in 90:
		if not actions.mic_active or mic.samples >= 4000:
			return
		await (Engine.get_main_loop() as SceneTree).process_frame
		actions.update(frame)


func _finish_capture() -> void:
	_release()
	for i in 90:
		if not actions.mic_active:
			return
		await (Engine.get_main_loop() as SceneTree).process_frame
		actions.update(frame)


func test_pipewire_hold_targets_only_the_live_serial_and_sends_exact_pcm_on_confirmation() -> void:
	if OS.get_name() != "Linux":
		return
	_mount()
	var fake := FakePipeWire.new()
	actions.driver = "PulseAudio"
	actions.use_pipewire(fake.launch)
	gaze.mic.stream = AudioStreamGenerator.new()
	frame.talk = true
	actions.update(frame)
	await _wait_for_pcm()
	check(actions.mic_active and not gaze.mic.playing and gaze.mic.samples == 4000, "external PCM only: " + actions.status)
	await _finish_capture()
	check(actions.can_send and peer.clips.is_empty(), "release only offers Send: " + actions.status)
	_send()
	check(peer.clips.size() == 1 and peer.bytes == 8044 and peer.last_wav.decode_u32(24) == 16000
		and peer.last_wav.decode_u16(22) == 1 and peer.last_wav.slice(44) == "Az".repeat(4000).to_ascii_buffer(), "unaltered mono s16 WAV")
	check(fake.commands.size() == 2, "one monitor and one capture")
	if fake.commands.size() == 2:
		# PipeWire applies PIPEWIRE_NODE, PIPEWIRE_PROPS and user stream.rules
		# after --target. Only use the launcher's socket and stock config.
		# In the private runtime dir there is no session bus for optional
		# realtime scheduling. Stream and graph diagnostics must stay on.
		var environment := PackedStringArray(["/usr/bin/env", "-i", "XDG_RUNTIME_DIR=" + OS.get_environment("XDG_RUNTIME_DIR"),
			"PIPEWIRE_CONFIG_DIR=/usr/share/pipewire", "PIPEWIRE_DEBUG=mod.rt:0"])
		check(fake.commands[0] == environment + PackedStringArray(["/usr/bin/pw-dump", "--monitor", "--raw", "--no-colors", "wivrn.*"]), "watch live WiVRn nodes in isolation")
		check(fake.commands[1].slice(0, environment.size()) == environment, "block inherited recording overrides")
		var record := fake.commands[1].slice(environment.size())
		check(record.slice(0, 6) == PackedStringArray(["/usr/bin/stdbuf", "-o0", "/usr/bin/pw-record", "--target", "1234", "--properties"]), "serial, never id or default")
		check(record[6] == JSON.stringify({"node.dont-fallback":true, "node.dont-reconnect":true, "node.dont-move":true, "node.follow-default-target":false}), "pin the route")
		check(record.slice(7) == PackedStringArray(["--raw", "--rate", "16000", "--channels", "1", "--format", "s16", "--sample-count", "4800000", "-"]), "bounded stdout only")
	session.free()


func test_pipewire_ignores_unrelated_graph_objects_but_not_headset_changes() -> void:
	if OS.get_name() != "Linux":
		return
	_mount()
	var fake := FakePipeWire.new()
	actions.use_pipewire(fake.launch)
	var port := '{"id":9,"type":"PipeWire:Interface:Port","info":{"props":{"object.path":"wivrn.sink:playback_0","node.id":8}}}'
	var other := '{"id":10,"type":"PipeWire:Interface:Node","info":{"state":"running","props":{"node.name":"wivrn.other","object.serial":7890}}}'
	for snapshot: String in [fake.GRAPH.trim_suffix("]") + "," + port + "]", fake.GRAPH + '\n[{"id":9,"info":null}]',
			fake.GRAPH + "\n[" + other + "]"]:
		fake.graph = snapshot
		_hold()
		await _wait_for_pcm()
		await _finish_capture()
		check(actions.can_send and peer.clips.is_empty(), "unrelated graph entry blocked Send: " + snapshot)
		actions.cancel()
		actions.update(frame)
	session.free()


func test_pipewire_lifetime_requires_visible_permission_and_live_headset_even_when_muted() -> void:
	if OS.get_name() != "Linux":
		return
	_mount()
	var fake := FakePipeWire.new()
	actions.driver = "PulseAudio"
	actions.use_pipewire(fake.launch)
	session.comfort.values.voice = 0
	for cause: String in ["permission", "indicator", "input", "output", "opening"]:
		match cause:
			"permission": frame.mic_permitted = false
			"indicator": frame.indicator_visible = false
			"input": actions.input = "Default"
			"output": actions.output = "Default"
			"opening": gaze.mic.tick.connect(func() -> void: actions.output = "Default", CONNECT_ONE_SHOT)
		_hold()
		check(not actions.mic_active and not actions.status.is_empty(), "refuse immediately: " + cause)
		_release()
		frame.mic_permitted = true
		frame.indicator_visible = true
		actions.input = "wivrn.source"
		actions.output = "wivrn.sink"
		actions.update(frame)
	check(fake.commands.is_empty(), "no launch without all gates")
	for cause: String in ["permission", "indicator", "output", "focus", "cancel", "exit"]:
		_hold()
		check(gaze.mic.samples == 0, "no shared Record bus frames")
		await _wait_for_pcm()
		check(gaze.mic.samples == 4000, "record before " + cause)
		match cause:
			"permission": frame.mic_permitted = false
			"indicator": frame.indicator_visible = false
			"output": actions.output = "Default"
			"focus": session.notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
			"cancel": actions.cancel()
			"exit":
				session.free()
				check(fake.stopped(), "reap both children at exit")
				break
		_release()
		check(not gaze.mic.recording and gaze.mic.samples == 0 and not actions.can_send, "discard on " + cause)
		for i in 30:
			await (Engine.get_main_loop() as SceneTree).process_frame
			if fake.stopped():
				break
		check(fake.stopped(), "prompt cleanup without further input: " + cause)
		frame.mic_permitted = true
		frame.indicator_visible = true
		actions.output = "wivrn.sink"
		session.notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
		actions.update(frame)
	check(peer.clips.is_empty(), "no interrupted audio sent")


func test_pipewire_only_tolerates_missing_process_latency_on_the_monitor() -> void:
	if OS.get_name() != "Linux":
		return
	_mount()
	var fake := FakePipeWire.new()
	actions.use_pipewire(fake.launch)
	var optional := fake.NO_PROCESS_LATENCY
	for diagnostic: String in [optional.repeat(2), optional + "stream error\n", optional.replace("res:-2 ", "res:-5 "),
			optional.trim_suffix("\n"), ""]:
		fake.monitor_stderr = diagnostic
		fake.recorder_stderr = optional if diagnostic.is_empty() else ""
		_hold()
		await _wait_for_pcm()
		await _finish_capture()
		check(actions.can_send == (diagnostic == optional.repeat(2)), "only complete optional monitor diagnostics allow Send: " + diagnostic)
		check(peer.clips.is_empty() and fake.stopped(), "no implicit send or surviving processes")
		actions.cancel()
		actions.update(frame)
	session.free()


func test_pipewire_refuses_unverified_nodes_before_starting_the_recorder() -> void:
	if OS.get_name() != "Linux":
		return
	_mount()
	var fake := FakePipeWire.new()
	actions.use_pipewire(fake.launch)
	var graph := fake.GRAPH
	var source := graph.get_slice('},{', 0) + '}'
	for bad: String in ["[]", "malformed", source + "]", source + "," + graph.substr(1),
			graph.replace("wivrn.source", "webcam"), graph.replace("Audio/Source", "Audio/Sink"),
			graph.replace("1234", "0"), graph.replace("1234", "-1"), graph.replace("1234", "5678"),
			graph.replace('"id":7', '"id":8'), graph.replace("running", "error")]:
		fake.graph = bad
		var before := fake.commands.size()
		frame.talk = true
		actions.update(frame)
		await _wait_for_pcm()
		await _finish_capture()
		check(fake.commands.size() == before + 1 and fake.stopped() and "WiVRn" in actions.status,
			"ambiguous graph must not open a recorder: " + bad)
		check(not actions.can_send and peer.clips.is_empty(), "no fallback")
		actions.cancel()
		actions.update(frame)
	session.free()


func test_pipewire_requires_an_uninterrupted_route_before_inserting_at_a_desk() -> void:
	if OS.get_name() != "Linux":
		return
	_mount()
	_seat()
	var fake := FakePipeWire.new()
	actions.driver = "PulseAudio"
	actions.use_pipewire(fake.launch)
	for cause: String in ["removed", "sink removed", "renamed", "source", "sink", "stream error", "exited", "suspended", "recovered"]:
		actions.update(frame)
		fake.recorder = "printf '%s' \"$1\"; read -r stop"
		if cause == "stream error":
			fake.recorder += "; printf denied >&2; read -r stop"
		frame.talk = true
		actions.update(frame)
		await _wait_for_pcm()
		check(desk.mic.samples == 4000 and not gaze.mic.recording, "desk PCM before " + cause)
		if desk.mic.samples != 4000:
			break
		match cause:
			"removed": fake.monitor_pipe.store_line('[{"id":7,"info":null}]')
			"sink removed": fake.monitor_pipe.store_line('[{"id":8,"info":null}]')
			"renamed": fake.monitor_pipe.store_line(fake.GRAPH.replace("wivrn.source", "wivrn.other"))
			"source": fake.monitor_pipe.store_line(fake.GRAPH.replace("1234", "9876"))
			"sink": fake.monitor_pipe.store_line(fake.GRAPH.replace("5678", "9876"))
			"stream error", "exited": fake.recorder_pipe.store_line("stop")
			"suspended": fake.monitor_pipe.store_line(fake.GRAPH.replace("running", "suspended"))
		if cause != "recovered":
			for i in 20:
				await (Engine.get_main_loop() as SceneTree).process_frame
				actions.update(frame)
				if not actions.can_cancel:
					break
			check(not actions.can_cancel and "WiVRn" in actions.status, "stop while held on " + cause)
		await _finish_capture()
		check(fake.stopped() and desk.mic.samples == 0, "both children reaped and PCM cleared: " + cause)
		if cause != "recovered":
			check(peer.clips.is_empty() and not actions.can_send and desk.dictation == Desk.Dictation.NONE, "discard on " + cause)
			continue
		check(peer.clips.size() == 1 and peer.last_wav.slice(44) == "Az".repeat(4000).to_ascii_buffer(), "next deliberate take inserts once")
		if peer.clips.size() == 1:
			_receipt(peer.clips[0])
			check(actions.can_send and _keys().is_empty(), "transcription does not submit")
			_enter()
			check(_keys().size() == 1 and str(_keys()[0].key) == "Enter", "confirmed terminal line")
	session.free()


func test_route_fallback_when_the_stream_opens_stops_the_mic_immediately() -> void:
	_mount()
	for seated: bool in [false, true]:
		if seated:
			_seat()
		actions.input = "WiVRn(microphone)"
		var mic := desk.mic if seated else gaze.mic
		mic.tick.connect(func() -> void: actions.input = "Default", CONNECT_ONE_SHOT)
		_hold()
		check(not mic.recording and mic.samples == 0 and "WiVRn" in actions.status, "no capture on a fallback input")
		actions.input = "WiVRn(microphone)"
		_release()
		check(not actions.can_send and peer.clips.is_empty(), "restoring the route never revives audio")
	session.free()


func _reply(confirm_id: String) -> void:
	peer.received.emit({"type":"voice.reply.text", "agent_key":"a", "confirm_id":confirm_id,
		"sentence_id":7, "text":"Reading", "final":false})
	var packet := PackedByteArray()
	packet.resize(18)
	packet.encode_u32(0, 1)
	packet.encode_u32(4, 7)
	packet.encode_u32(12, 2)
	packet.encode_s16(16, 1234)
	peer.pcm.emit(packet)
	actions.update(frame)


func test_replay_needs_only_output_and_interrupts_the_spatial_reply() -> void:
	_mount()
	actions.driver = "PulseAudio"
	frame.mic_permitted = false
	for cause: String in ["replay", "cancel", "blur", "output", "disconnect"]:
		frame.replay = true
		actions.update(frame)
		actions.update(frame)
		check(peer.frames.size() == 1 and str(peer.frames[0].type) == "speech.replay" and actions.can_cancel, "one replay per press without mic access")
		if peer.frames.is_empty():
			break
		var id := str(peer.frames[0].confirm_id)
		frame.replay = false
		frame.target = ""
		_reply("wrong")
		check(gaze.speaker.queue.is_empty(), "reject an unrelated reply")
		_reply(id)
		var source := binder.stations[binder.seating.location("a").y - 1].cues.actor
		var actual: Node3D = gaze.speaker.roaming_source.get_ref() if gaze.speaker.roaming_source else null
		check(actual == source and gaze.speaker.queue.size() == 1
			and gaze.speaker.queue[0].data.size() == 2 and actions.recipient == "Alba", "verified PCM follows the agent when looking away")
		match cause:
			"replay": frame.replay = true
			"cancel": frame.cancel = true
			"blur": frame.focused = false
			"output": actions.output = "Default"
			"disconnect":
				peer.host_state = "reconnecting"
				peer.received.emit({"type":"link.state"})
		actions.update(frame)
		_reply(id)
		check(not actions.can_cancel and gaze.speaker.queue.is_empty() and not gaze.speaker.roaming_source, "stop and ignore late reply on " + cause)
		frame.target = "a"
		frame.focused = true
		frame.replay = false
		frame.cancel = false
		actions.output = "wivrn.sink"
		peer.host_state = "connected"
		actions.update(frame)
		peer.frames.clear()
	check(peer.clips.is_empty(), "replay cannot deliver a clip")
	session.free()


func test_voice_reply_uses_headset_or_stays_muted() -> void:
	_mount()
	actions.output = "Default"
	_hold()
	check(not actions.mic_active and "output" in actions.status, "refuse unverified output before talk")
	_release()
	frame.replay = true
	actions.update(frame)
	check(peer.frames.is_empty() and "output" in actions.status, "no replay on PC speakers")
	frame.replay = false
	actions.update(frame)
	actions.output = "WiVRn"
	for muted: bool in [true, false]:
		session.comfort.values.voice = 0 if muted else 100
		_hold()
		_release()
		_send()
		if peer.clips.is_empty():
			check(false, "voice was not sent")
			break
		var clip := peer.clips[-1]
		check(peer.frames[0].has("voice") != muted, "only request audible replies when enabled")
		_receipt(clip)
		_reply("talk-%d" % clip)
		check(actions.can_cancel != muted and gaze.speaker.queue.is_empty() == muted, "muted talk still sends without playback")
		if not muted:
			frame.replay = true
			actions.update(frame)
			check(not actions.can_cancel and gaze.speaker.queue.is_empty() and str(peer.frames[-1].type) == "voice.cancel", "X interrupts spoken answer")
		frame.trigger = false
		actions.update(frame)
		peer.frames.clear()
	session.free()


func _seat(grant := "token") -> void:
	if not binder.range_eye:
		binder.range_eye = Camera3D.new()
		session.add_child(binder.range_eye)
	binder.range_eye.global_position = binder.desk_for_agent("a").global_position
	session.focus("a")
	check(session.focused_agent_key == "a", "in range of the selected desk")
	frame.seated = true
	desk.begin()
	if grant:
		peer.received.emit({"type":"terminal.state", "agent_key":"a", "ready":true, "input_id":grant})
	frame.trigger = false
	_release()
	peer.frames.clear()


func _enter() -> void:
	frame.pointing = Actions.Confirmation.ENTER
	frame.trigger = true
	actions.update(frame)


func _receipt(id: int, error := "") -> void:
	peer.received.emit({"type":"voice.end", "clip_id":id, "error":error})
	actions.update(frame)


func _keys() -> Array[Dictionary]:
	return peer.frames.filter(func(sent: Dictionary) -> bool: return str(sent.type) == "terminal.key")


func test_seated_insertion_is_silent_and_needs_a_separate_enter() -> void:
	_mount()
	peer.voices.state = "absent"
	session.mirror.machines.m.speech = false
	_seat("")
	_hold()
	check(not desk.mic.recording and peer.frames.is_empty(), "arrival alone isn't a grant")
	_seat()
	_hold()
	check(desk.mic.recording and actions.mic_active and not gaze.mic.recording and actions.recipient == "Alba", "desk owns the only mic")
	_release()
	check(peer.frames.size() == 1 and str(peer.frames[0].type) == "voice.begin" and str(peer.frames[0].input_id) == "token"
		and peer.clips == [peer.frames[0].clip_id] and peer.bytes == 8044, "dictation uses the granted terminal even without voices")
	var clip := peer.clips[-1] if peer.clips else 0
	_enter()
	_receipt(clip + 1)
	check(not actions.can_send and _keys().is_empty(), "unrelated receipt cannot enable Enter")
	_receipt(clip)
	_enter()
	check(actions.confirmation == Actions.Confirmation.ENTER and _keys().is_empty(), "held trigger cannot submit on receipt")
	peer.received.emit({"type":"voice.reply.text", "confirm_id":"talk-%d" % clip, "agent_key":"a", "sentence_id":1, "text":"quiet", "final":true})
	check(gaze.speaker.queue.is_empty() and not gaze.speaker.playing, "desk never plays a voice reply")
	frame.trigger = false
	actions.update(frame)
	_send()
	check(_keys().is_empty(), "Send is not Enter")
	frame.trigger = false
	actions.update(frame)
	_enter()
	_enter()
	check(_keys().size() == 1 and str(_keys()[0].key) == "Enter" and str(_keys()[0].input_id) == "token" and not actions.can_send, "one deliberate Enter")
	session.free()


func test_seated_transcription_timeout_does_not_claim_the_clip_was_unsent() -> void:
	_mount()
	_seat()
	_hold()
	_release()
	check(peer.clips.size() == 1, "the transcription clip has already left the headset")
	actions.now += Actions.PENDING_MS
	actions.update(frame)
	check(actions.status == "Dictation timed out. Check the terminal.", "transcription timeout: " + actions.status)
	_receipt(peer.clips[0])
	_enter()
	check(not actions.can_send and _keys().is_empty(), "a late receipt cannot enable Enter")
	session.free()


func test_laptop_waits_for_the_actor_and_terminal_then_cancels_on_fold() -> void:
	_mount()
	session.reduced_motion = true
	binder.prepare_lounge()
	check(binder.move_lead("a", Voice.Binder.Seating.DESKS + 1, RID()), "move to the laptop")
	_seat()
	_hold()
	check(not desk.mic.recording, "grant alone cannot start a take before the laptop opens")
	_release()
	binder._process(0.1)
	var laptop := binder.desk_for_agent("a")
	check(laptop and (laptop.get_node("monitor_surface") as Node3D).is_visible_in_tree(), "laptop presented")
	_hold()
	check(actions.mic_active, "dictate at a settled laptop")
	desk.fold_seated(true)
	_release()
	check(not desk.mic.recording and peer.clips.is_empty() and not actions.can_send, "fold discards before release")
	session.free()


func test_seated_late_or_stale_success_never_submits() -> void:
	_mount()
	for cause: String in ["blur", "limit", "early", "cancel", "failed", "prompt", "identity", "grant", "depart", "tracking", "move"]:
		_seat()
		_hold()
		var clip: int = peer.frames[0].clip_id if peer.frames else 0
		check(desk.mic.recording and clip > 0, "record before " + cause)
		var count := peer.clips.size()
		match cause:
			"blur": frame.focused = false
			"limit": desk.mic.limit_reached.emit()
			"early": _receipt(clip)
			_: pass
		_release()
		if cause in ["blur", "limit", "early"]:
			check(peer.clips.size() == count, "discard interrupted desk audio: " + cause)
		else:
			check(peer.clips.size() == count + 1, "insert without Enter")
		_receipt(clip, "refused" if cause == "failed" else "")
		match cause:
			"cancel": frame.cancel = true
			"prompt": session.mirror.agents.a.pendingPrompt = true
			"identity": session.mirror.agents.a.target.binding = "other"
			"grant":
				peer.received.emit({"type":"terminal.state", "agent_key":"a", "ready":true, "input_id":"next", "message":""})
				desk.begin()
				peer.received.emit({"type":"terminal.state", "agent_key":"a", "ready":true, "input_id":"next"})
			"depart": session.depart()
			"tracking": frame.tracked = false
			"move":
				session.reduced_motion = true
				binder.prepare_lounge()
				check(binder.move_lead("a", Voice.Binder.Seating.DESKS + 1, RID()), "move during review")
		_enter()
		frame.cancel = false
		frame.focused = true
		frame.tracked = true
		frame.trigger = false
		_receipt(clip)
		_enter()
		check(not desk.mic.recording and not actions.can_send and _keys().is_empty(), "never submit on " + cause)
		session.mirror.agents.a.pendingPrompt = false
		session.mirror.agents.a.target.binding = "session"
		desk.close()
	session.free()
