extends SceneTree

const Desktop = preload("res://core/interaction/desktop.gd")
const Loader = preload("res://core/world_loader.gd")
const Card = preload("res://core/settings/graphics_card.gd")
const SessionState = preload("res://core/session.gd")
const Sheep = preload("res://characters/sheep/sheep_brain.gd")

class Peer extends "res://core/link/link.gd":
	var frames: Array[Dictionary] = []
	func send(frame: Dictionary) -> void:
		frames.append(frame)

var peer := Peer.new()
var controls := Desktop.new()
var capture := AudioEffectCapture.new()
var loader := Loader.new()
var card := Card.new()
var shots := OS.get_environment("SPEECH_SHOTS")
var images: Dictionary[String, Image] = {}


func _initialize() -> void:
	_run.call_deferred()


func _key(key: Key) -> void:
	var k := InputEventKey.new()
	k.keycode = key
	if key == KEY_V:
		k.unicode = 118
	for down: bool in [true, false]:
		k.pressed = down
		root.push_input(k)


func _shot(label: String) -> void:
	if not shots.is_empty():
		for i in 5:
			await RenderingServer.frame_post_draw
		images[label] = root.get_texture().get_image()


func _run() -> void:
	var session := root.get_node("Session") as SessionState
	peer.mirror = session.mirror
	session.link = peer
	peer.state = Peer.State.READY
	root.add_child(loader)
	card.hide()
	root.add_child(card)
	loader.switch_to(&"meridian")
	var room := loader.world
	session.mirror.apply({"type":"world.snapshot", "rev":1, "machines":{"m":{"name":"Sky", "drive":true}}, "agents":{
		"0":{"key":"0", "machineId":"m", "label":"Other"},
		"a":{"key":"a", "label":"Alba", "attention":"working", "machineId":"m", "terminalId":"t", "paneId":"p",
		"agentKind":"pi", "freshness":"live", "target":{"binding":"one"}, "capabilities":{"send":true, "speak":true}}}})
	room.add_child(controls)
	controls.setup(room, loader.user, card, loader.binder)
	controls.terminal.mic.stream = null
	controls.set_physics_process(false)
	for frame in 6:
		await physics_frame
		await process_frame
	for tick in 240:
		controls.advance(1.0 / 60)
	_key(KEY_TAB)
	_key(KEY_TAB)
	_key(KEY_ENTER)
	for tick in 1100:
		controls.advance(1.0 / 60)
	assert(controls.walk.seated and session.focused_agent_key == "a")
	var eye := controls.walk.eye
	var monitor := eye.transform
	var cells: Array[Dictionary] = []
	for line: String in ["Observatory   /   Sky survey", "", "  Atlas     working", "", "  Reading the star chart..."]:
		for ch in line.rpad(64):
			cells.append({"text":ch, "width":1, "flags":0, "fg":null, "bg":null})
	session.terminal_view.receive({"type":"desk.terminal.grid", "agent_key":"a", "seq":1,"cols":64,"rows":18,"cells":cells})
	assert(peer.frames[-1].type == "terminal.begin")
	peer.received.emit({"type":"terminal.state", "agent_key":"a", "ready":true, "input_id":"grant", "message":""})
	capture.buffer_length = 4
	var bus := AudioServer.get_bus_index("Voice")
	AudioServer.add_bus_effect(bus, capture)
	await create_timer(0.16).timeout
	if not shots.is_empty():
		await create_timer(3.2).timeout
	await _shot("monitor")
	for key: Key in [KEY_ESCAPE, KEY_V, KEY_NONE, KEY_M]:
		var mute := key == KEY_M
		if mute:
			session.mirror.agents.a.species = "penguin"
			session.mirror.changed.emit()
		peer.frames.clear()
		session.comfort.values.reduce_motion = key == KEY_V
		session.comfort.changed.emit()
		if key == KEY_ESCAPE:
			_key(KEY_F11)
			assert(controls.terminal.screen.visible)
		_key(KEY_ENTER)
		var receipt := peer.frames[-1]
		assert(receipt.type == "terminal.key" and receipt.key == "Enter" and receipt.speak)
		var frame := {"type":"voice.reply.text", "agent_key":"a", "confirm_id":receipt.input_id,
			"sentence_id":12, "text":"Orion is rising just above the eastern horizon.", "final":false}
		peer.received.emit(frame)
		var packet := PackedByteArray()
		packet.resize(16 + 96000)
		packet.encode_u32(0, 1)
		packet.encode_u32(4, 12)
		packet.encode_u32(12, 2)
		for i in 48000:
			packet.encode_s16(16 + 2 * i, roundi(sin(i * TAU * 660 / 24000) * 5600))
		peer.pcm.emit(packet)
		frame.final = true
		peer.received.emit(frame)
		await process_frame
		await process_frame
		if session.reduced_motion:
			assert(eye.transform != monitor)
		for tick in 45:
			controls.advance(1.0 / 60)
		await create_timer(0.34).timeout
		var actor := loader.binder.stations[1].cues.actor
		var sheep := actor as Sheep
		if mute:
			var jaw := actor.get_node("Head/Jaw") as Node3D
			assert(jaw.rotation.x > 0.1 and controls.caption.speaker.global_position.distance_to(jaw.global_position) < 0.01)
		else:
			assert(sheep.input.speaking_envelope > 0.1 and sheep.input.user_position.is_equal_approx(eye.global_position))
		assert(eye.transform != monitor and controls.caption.visible)
		assert(not controls.terminal.screen.visible, "fullscreen must not obscure a spoken reply")
		if key == KEY_ESCAPE:
			await _shot("speaking")
		capture.clear_buffer()
		await create_timer(0.30).timeout
		var cutoff := capture.get_frames_available()
		if mute:
			session.comfort.values.speak_replies = false
			session.comfort.changed.emit()
		elif key == KEY_NONE:
			var button := controls.caption.stop_button
			var pos := button.get_global_rect().get_center() - Vector2(button.get_viewport_rect().size) / 2
			var pixel := eye.unproject_position(controls.caption.to_global(Vector3(pos.x, -pos.y, 0) * controls.caption.pixel_size))
			for down: bool in [true, false]:
				var click := InputEventMouseButton.new()
				click.position = pixel
				click.button_index = MOUSE_BUTTON_LEFT
				click.pressed = down
				root.push_input(click)
		else:
			_key(key)
		if key == KEY_V:
			var typed: Dictionary = peer.frames.pop_back()
			assert(typed.type == "terminal.key" and typed.text == "v" and not controls.terminal.mic.recording)
		assert(peer.frames[-1].type == "speech.stop" and session.focused_agent_key == "a")
		peer.received.emit(frame)
		peer.pcm.emit(packet)
		for tick in 45:
			controls.advance(1.0 / 60)
		await create_timer(0.26).timeout
		if mute:
			assert((actor.get_node("Head/Jaw") as Node3D).rotation.x == 0)
			session.comfort.values.speak_replies = true
			session.comfort.changed.emit()
		else:
			assert(sheep.input.speaking_envelope == 0)
		assert(eye.transform.is_equal_approx(monitor))
		if key == KEY_ESCAPE:
			assert(controls.terminal.screen.visible, "restore fullscreen after speech")
			_key(KEY_ESCAPE)
			assert(controls.walk.seated and not controls.terminal.screen.visible)
		var mix := capture.get_buffer(capture.get_frames_available())
		var last := -1
		var gap := 0
		for i in mix.size():
			if mix[i].length() > 0.0001:
				if last >= 0 and i < cutoff:
					gap = maxi(gap, i - last - 1)
				last = i
		# A continuous tone must survive even a full Dummy mixer burst.
		assert(gap < 0.002 * AudioServer.get_mix_rate(), "Silent frames inside tone: %d" % gap)
		var tail := (last - cutoff) * 1000 / AudioServer.get_mix_rate()
		print("Voice frames=", mix.size(), " tail_ms=", tail)
		assert(last > 0 and tail <= 100 and tail > -50)
	session.mirror.agents.a.pendingPrompt = true
	session.mirror.changed.emit()
	_key(KEY_UP)
	assert(peer.frames[-1].key == "Up")
	_key(KEY_ENTER)
	assert(peer.frames[-1].key == "Enter" and not peer.frames[-1].speak, "approval stays in the TUI")
	AudioServer.remove_bus_effect(bus, AudioServer.get_bus_effect_count(bus) - 1)
	await _shot("restored")
	card.show()
	await create_timer(0.12).timeout
	for node in card.find_children("*", "CheckBox", true, false):
		var toggle := node as CheckBox
		if toggle.text == "Speak replies to my questions":
			toggle.grab_focus()
			(card.find_child("*ScrollContainer*", true, false) as ScrollContainer).ensure_control_visible(toggle)
	await _shot("settings")
	loader.queue_free()
	await create_timer(0.25).timeout
	for label in images:
		assert(images[label].save_png(shots.path_join(label + ".png")) == OK)
	quit()
