extends "res://tests/case.gd"

const Voice = preload("res://core/interaction/gaze_voice.gd")
const Peer = preload("res://tests/cards/test_desk.gd").Peer
const Room = preload("res://worlds/meridian/meridian.tscn")
const SettingsCard = preload("res://core/settings/graphics_card.gd")

var session: Voice.SessionState
var peer: Peer
var binder: Voice.Binder
var talk: Voice
var status: Label


func _agent(key: String, label: String, extra := {}) -> Dictionary:
	var row := {
		"key": key,
		"label": label,
		"machineId": "m1",
		"workspaceId": "w1",
		"workspaceLabel": "alpha",
		"terminalId": "t-" + key,
		"paneId": "p-" + key,
		"agentKind": "pi",
		"freshness": "live",
		"attention": "idle",
		"previewStamp": "0".repeat(63) + key.substr(0, 1).to_lower().sha256_text().substr(0, 1),
		"target": {"binding": "b-" + key},
		"capabilities": {"dictate": true, "speak": false},
	}
	for k: String in extra:
		row[k] = extra[k]
	return row


func _mount(agents: Dictionary, voices_state := "absent", machine_drive := true, machine_speech := false, dictation_missing := "") -> void:
	session = Voice.SessionState.new()
	peer = Peer.new()
	binder = Voice.Binder.new()
	talk = Voice.new()
	var room := Room.instantiate() as Node3D
	(Engine.get_main_loop() as SceneTree).root.add_child(session)
	session.add_child(room)
	session.link = peer
	peer.state = Peer.State.READY
	peer.host_state = "connected"
	peer.voices = {"state": voices_state, "received": 0, "total": 0}
	if not dictation_missing.is_empty():
		peer.voices["dictation_missing"] = dictation_missing
	room.add_child(binder)
	binder.mount(session, room, "")
	session.mirror.apply({
		"type": "world.snapshot", "rev": 1,
		"machines": {"m1": {"name": "Sky", "state": "connected", "freshness": "live", "drive": machine_drive, "speech": machine_speech}},
		"agents": agents,
	})
	session.add_child(talk)
	talk.setup(session, binder)
	talk.room_names = PackedStringArray(["Hall", "Studio", "Study"])
	talk.mic.stream = null
	status = talk.get_node("VoiceStatus")


func _key(code: Key, alt := false, shift := false, ctrl := false) -> InputEventKey:
	var ev := InputEventKey.new()
	ev.keycode = code
	ev.alt_pressed = alt
	ev.shift_pressed = shift
	ev.ctrl_pressed = ctrl
	ev.pressed = true
	return ev


func _feed_audio() -> void:
	var samples := PackedVector2Array()
	samples.resize(4000)
	talk.mic.feed(samples, 16000)


func _cleanup() -> void:
	session.free()


func test_room_broadcast_works_without_tts_skips_helpers_and_blocked() -> void:
	var agents := {
		"a": _agent("a", "Alba"),
		"b": _agent("b", "Beryl"),
		"c": _agent("c", "Cora", {"pendingPrompt": true}),
		"h": _agent("h", "Helper", {"helper": true, "parentKey": "a", "paneId": "p-a"}),
		"z": _agent("z", "Zed", {"workspaceId": "w2", "workspaceLabel": "beta"}),
	}
	_mount(agents, "absent", true, false)
	var a_place := binder.seating.location("a")
	var b_place := binder.seating.location("b")
	var z_place := binder.seating.location("z")
	check(a_place.x == 1 and b_place.x == 1, "a and b share floor 1")
	var a_room := floori((a_place.y - 1) / float(Voice.Binder.Seating.ROOM))
	var b_room := floori((b_place.y - 1) / float(Voice.Binder.Seating.ROOM))
	var z_room := floori((z_place.y - 1) / float(Voice.Binder.Seating.ROOM))
	check(a_room == b_room and z_room != a_room, "alpha leads share a room separate from beta")

	check(talk.handle(_key(KEY_V, true), "", a_room), "Alt+V starts room broadcast")
	check(talk.mic.recording, "mic is recording")
	check("alpha · 2 agents listening · 1 skipped" in status.text, "banner shows room, count, and skipped: " + status.text)
	check("Alt+V send" in status.text, "banner shows Alt+V send hint")
	var begins := peer.frames.filter(func(f: Dictionary) -> bool: return f.type == "broadcast.begin")
	check(begins.size() == 1, "sent broadcast.begin")
	var first_begin: Dictionary = begins[0]
	var raw_targets: Array = first_begin.targets
	var target_keys: Array = raw_targets.map(func(t: Dictionary) -> String: return t.agent_key)
	target_keys.sort()
	check(target_keys == ["a", "b"], "only eligible leads in room targeted")
	check(not talk.speaker.roaming_source, "broadcast never attaches TTS speaker")

	# Plain V and Shift+V must not send or hijack an active broadcast.
	check(talk.handle(_key(KEY_V, false), "a", a_room), "plain V swallowed during broadcast")
	check(talk.mic.recording, "plain V does not stop broadcast")
	check(not talk.handle(_key(KEY_V, false, true), "a", a_room), "Shift+V ignored")

	_feed_audio()
	check(talk.handle(_key(KEY_V, true), "", a_room), "second Alt+V sends broadcast")
	check(not talk.mic.recording and "Transcribing for alpha…" in status.text, "status shows transcribing for room")
	check(peer.clips.size() == 1, "one clip sent for broadcast")

	peer.received.emit({"type": "voice.end", "clip_id": peer.clips[-1], "error": "", "sent": 2, "skipped": 0})
	check(status.text == "Sent to 2 agents · 1 skipped", "receipt preserves pre-recording excluded count: " + status.text)
	_cleanup()


func test_clean_room_receipt_shows_scope_when_none_skipped() -> void:
	var agents := {
		"a": _agent("a", "Alba"),
		"b": _agent("b", "Beryl"),
	}
	_mount(agents, "absent", true, false)
	var a_place := binder.seating.location("a")
	var a_room := floori((a_place.y - 1) / float(Voice.Binder.Seating.ROOM))
	check(talk.handle(_key(KEY_V, true), "", a_room), "Alt+V starts clean room broadcast")
	_feed_audio()
	check(talk.handle(_key(KEY_V, true), "", a_room), "second Alt+V sends")
	peer.received.emit({"type": "voice.end", "clip_id": peer.clips[-1], "error": "", "sent": 2, "skipped": 0})
	check(status.text == "Sent to 2 agents · alpha", "clean room receipt shows count and scope: " + status.text)
	_cleanup()


func test_lobby_broadcast_targets_whole_floor() -> void:
	var agents := {
		"a": _agent("a", "Alba"),
		"z": _agent("z", "Zed", {"workspaceId": "w2", "workspaceLabel": "beta"}),
	}
	_mount(agents, "absent", true, false)
	check(talk.handle(_key(KEY_V, true), "", -1), "Alt+V in lobby starts floor broadcast")
	check("Floor 01 · 2 agents listening" in status.text, "banner shows Floor 01 and count: " + status.text)
	var begins := peer.frames.filter(func(f: Dictionary) -> bool: return f.type == "broadcast.begin")
	check(begins.size() == 1, "one broadcast.begin sent")
	var first_begin: Dictionary = begins[0]
	var raw_targets: Array = first_begin.targets
	check(raw_targets.size() == 2, "both floor rooms targeted")

	_feed_audio()
	check(talk.handle(_key(KEY_V, true), "", -1), "second Alt+V sends floor broadcast")
	peer.received.emit({"type": "voice.end", "clip_id": peer.clips[-1], "error": "", "sent": 1, "skipped": 1})
	check(status.text == "Sent to 1 agent · 1 skipped", "partial delivery receipt: " + status.text)
	_cleanup()


func test_shift_v_ignored_and_remapped_talk_key_moves_broadcast() -> void:
	var agents := {"a": _agent("a", "Alba")}
	_mount(agents)
	var prev_path: String = session.comfort.get("_path")
	var prev_talk: Key = session.comfort.keys["talk"]
	session.comfort.set("_path", "user://test-broadcast-remap-%d.cfg" % Time.get_ticks_usec())
	check(not talk.handle(_key(KEY_V, false, true), "a", 0), "Shift+V stays unhandled")
	check(session.comfort.remap("talk", KEY_T), "remap talk to T")
	check(not talk.handle(_key(KEY_V, true), "", 0), "old Alt+V no longer triggers")
	check(talk.handle(_key(KEY_T, true), "", 0), "new Alt+T triggers broadcast")
	check("Alt+T send" in status.text, "banner follows remapped talk key: " + status.text)
	check(talk.handle(_key(KEY_ESCAPE), "", 0), "Esc cancels broadcast")
	check(not talk.mic.recording, "mic stopped after Esc")
	check(peer.frames.any(func(f: Dictionary) -> bool: return f.type == "voice.cancel"), "voice.cancel emitted")
	session.comfort.remap("talk", prev_talk)
	session.comfort.set("_path", prev_path)
	_cleanup()


func test_empty_and_refusal_hints() -> void:
	_mount({})
	check(talk.handle(_key(KEY_V, true), "", 0), "empty room handled")
	check(status.text == "No agents in Hall.", "empty room uses world room_name: " + status.text)
	check(talk.handle(_key(KEY_V, true), "", -1), "empty floor handled")
	check(status.text == "No agents on this floor.", "empty floor hint: " + status.text)
	_cleanup()

	_mount({"a": _agent("a", "Alba", {"pendingPrompt": true})})
	check(talk.handle(_key(KEY_V, true), "", -1), "all blocked handled")
	check(status.text == "All agents here are waiting on a prompt.", "all blocked hint: " + status.text)
	_cleanup()

	_mount({"a": _agent("a", "Alba")}, "absent", false)
	check(talk.handle(_key(KEY_V, true), "", -1), "no drive handled")
	check(status.text == "Drive permission required.", "drive hint: " + status.text)
	_cleanup()

	_mount({"a": _agent("a", "Alba", {"capabilities": {"dictate": false, "speak": false}})}, "absent", true, false, "local")
	check(talk.handle(_key(KEY_V, true), "", -1), "missing dictation handled")
	check("Speech to text isn't installed" in status.text, "dictation hint: " + status.text)
	_cleanup()


func test_mid_recording_invalidation_drops_target_and_cancels_when_empty() -> void:
	var agents := {"a": _agent("a", "Alba"), "b": _agent("b", "Beryl")}
	_mount(agents)
	check(talk.handle(_key(KEY_V, true), "", -1), "start broadcast")
	check("2 agents listening" in status.text, "initial count 2")

	var updated := agents.duplicate(true)
	updated["b"]["pendingPrompt"] = true
	session.mirror.apply({
		"type": "world.snapshot", "rev": 2,
		"machines": {"m1": {"name": "Sky", "state": "connected", "freshness": "live", "drive": true, "speech": false}},
		"agents": updated,
	})
	check(talk.mic.recording, "broadcast stays open with 1 remaining target")
	check("1 agent listening · 1 skipped" in status.text, "banner updated after drop: " + status.text)
	var drops := peer.frames.filter(func(f: Dictionary) -> bool: return f.type == "broadcast.drop")
	check(drops.size() == 1, "one broadcast.drop sent")
	if drops.size() == 1:
		var drop: Dictionary = drops[0]
		check(str(drop.get("agent_key", "")) == "b", "broadcast.drop sent for b")

	# Clearing b's prompt before send must not re-add it.
	updated["b"]["pendingPrompt"] = false
	session.mirror.apply({
		"type": "world.snapshot", "rev": 3,
		"machines": {"m1": {"name": "Sky", "state": "connected", "freshness": "live", "drive": true, "speech": false}},
		"agents": updated,
	})
	check("1 agent listening · 1 skipped" in status.text, "b stays skipped after prompt clears: " + status.text)

	updated["a"]["pendingPrompt"] = true
	session.mirror.apply({
		"type": "world.snapshot", "rev": 4,
		"machines": {"m1": {"name": "Sky", "state": "connected", "freshness": "live", "drive": true, "speech": false}},
		"agents": updated,
	})
	check(not talk.mic.recording, "broadcast cancelled when all targets invalid")
	check(peer.frames.any(func(f: Dictionary) -> bool: return f.type == "voice.cancel"), "cancel sent when empty")
	_cleanup()


func test_settings_shows_alt_talk_shortcut() -> void:
	var session_node := (Engine.get_main_loop() as SceneTree).root.get_node("Session")
	var comfort: RefCounted = session_node.get("comfort")
	var prev_path: String = comfort.get("_path")
	var keys_dict: Dictionary = comfort.get("keys")
	var prev_talk: Key = keys_dict["talk"]
	comfort.set("_path", "user://test-broadcast-settings-%d.cfg" % Time.get_ticks_usec())
	comfort.call("remap", "talk", KEY_V)
	var card := SettingsCard.new()
	(Engine.get_main_loop() as SceneTree).root.add_child(card)
	var label := card.find_child("BroadcastToRoomFloor", true, false) as Label
	check(label != null and label.text == "Alt+V", "settings displays Alt+V: " + (label.text if label else "null"))
	comfort.call("remap", "talk", KEY_T)
	card.hide()
	card.show()
	check(label != null and label.text == "Alt+T", "settings updates after talk remap: " + (label.text if label else "null"))
	card.free()
	comfort.call("remap", "talk", prev_talk)
	comfort.set("_path", prev_path)


func test_broadcast_countdown_survives_mid_recording_drop_and_cancels_on_timeout() -> void:
	var agents := {"a": _agent("a", "Alba"), "b": _agent("b", "Beryl")}
	_mount(agents)
	check(talk.handle(_key(KEY_V, true), "", -1), "start broadcast")
	check("left" not in status.text, "no countdown before final 30s")
	_feed_audio()
	talk.mic._deadline = Time.get_ticks_msec() + 14500
	talk.mic._process(0.016)
	check("Floor 01 · 2 agents listening · 15s left" in status.text and "Alt+V send" in status.text,
		"broadcast banner shows countdown: " + status.text)

	var updated := agents.duplicate(true)
	updated["b"]["pendingPrompt"] = true
	session.mirror.apply({
		"type": "world.snapshot", "rev": 2,
		"machines": {"m1": {"name": "Sky", "state": "connected", "freshness": "live", "drive": true, "speech": false}},
		"agents": updated,
	})
	check("Floor 01 · 1 agent listening · 1 skipped · 15s left" in status.text and "Alt+V send" in status.text,
		"countdown survives mid-recording drop: " + status.text)

	talk.mic._deadline = Time.get_ticks_msec() - 1
	talk.mic._process(0.016)
	check(not talk.mic.recording and peer.clips.is_empty() and status.text == "Recording timed out. Not sent.",
		"broadcast cancels on timeout: " + status.text)
	check(peer.frames.any(func(f: Dictionary) -> bool: return f.type == "voice.cancel"), "voice.cancel emitted on broadcast timeout")
	_cleanup()
