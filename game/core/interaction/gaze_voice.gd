extends CanvasLayer

signal engaged(agent_key: String)

const SessionState = preload("res://core/session.gd")
const Board = preload("res://core/presentation/operations_board.gd")
const Binder = preload("res://core/presentation/desk_binder.gd")
const UNAVAILABLE := "Agent changed or unavailable. Check the desk."
const SETUP_HINTS := {
	"absent": "Voices are off. Turn them on in Settings → Voices.",
	"installing": "Voices are still downloading. See Settings → Voices.",
	"unsupported": "This PC can't run the voices.",
}
const DICTATION_HINTS := {
	"local": "Speech to text isn't installed on this PC. See the README.",
	"host": "Speech to text isn't set up in Ovis. See the README.",
	"off": "Speech to text is turned off in config.json. See the README.",
}
const PREPARE_SUBMIT_SECONDS := 15.0
const PREPARE_AFTER_SEND_SECONDS := 3.0
const REPLY_LABEL_SECONDS := 1.5
var mic := preload("res://core/voice/mic.gd").new()
var speaker := preload("res://core/voice/speaker.gd").new()
var room_names := PackedStringArray()
var _status := Label.new()
var _timeout := Timer.new()
var _session: SessionState
var _binder: Binder
var _identity: Array = []
var _key := ""
var _live_key := ""
var _stamp := ""
var _unbound := false
var _pane_identity: Array = []
var _send_state: Array = []
var _label := ""
var _voice := ""
var _clip := 0
var _local := false
var _pending := PackedByteArray()
var _submitting := false
var _preparing := false
var _sent := false
var _replaying := false
var _final := false
# The early answer was sent whole and the agent works on.
var _waiting := false
var _ending := ""
var _actor: WeakRef
var _broadcast := false
var _broadcast_scope := ""
var _broadcast_floor := 0
var _broadcast_targets: Array[Dictionary] = []
var _broadcast_excluded := 0
var _broadcast_dropped := 0


func setup(session: SessionState, binder: Binder) -> void:
	_session = session
	_binder = binder
	_status.name = "VoiceStatus"
	_status.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status.modulate = Color("ffda92")
	_status.add_theme_constant_override("outline_size", 6)
	add_child(_status)
	_status.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM)
	_status.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_status.grow_vertical = Control.GROW_DIRECTION_BEGIN
	mic.name = "Mic"
	add_child(mic)
	mic.setup(_status)
	mic.limit_reached.connect(stop.bind("Recording timed out. Not sent."))
	mic.countdown_changed.connect(_on_countdown_changed)
	speaker.name = "Speaker"
	add_child(speaker)
	speaker.mount()
	speaker.source_lost.connect(_source_lost)
	add_child(_timeout)
	_timeout.one_shot = true
	_timeout.timeout.connect(_status.hide)
	_session.link.received.connect(_receive)
	_session.link.pcm.connect(speaker.chunk)
	_session.link.state_changed.connect(_validate)
	_binder.changed.connect(_validate)
	_session.comfort.changed.connect(_output_changed)


func _row(key: String) -> Dictionary:
	var row: Dictionary = _session.mirror.agents.get(key, {})
	return {} if _session.is_agent_hidden(row) else row


func _refusal(row: Dictionary) -> String:
	var caps: Dictionary = row.get("capabilities", {})
	var machine: Dictionary = _session.mirror.machines.get(row.get("machineId"), {})
	if not _session.speech_supported() or not machine.get("speech", false) \
		or row.get("freshness") != "live" or not row.get("previewStamp") or not row.get("terminalId") \
		or row.get("refusal") or not row.get("agentKind"):
		return UNAVAILABLE
	if not machine.get("drive"):
		return "Drive permission required."
	if row.get("pendingPrompt") or row.get("attention") == "blocked":
		return "Resolve the prompt at the desk first."
	if caps.get("speak") and not caps.get("dictate"):
		return DICTATION_HINTS.get(_session.link.voices.get("dictation_missing"), "Voice input unavailable.")
	return "" if caps.get("speak") else "Voice input unavailable."


func _replay_refusal(row: Dictionary) -> String:
	var caps: Dictionary = row.get("capabilities", {})
	var machine: Dictionary = _session.mirror.machines.get(row.get("machineId"), {})
	if not _session.speech_supported() or not machine.get("speech", false) \
		or row.get("freshness") != "live" or not row.get("previewStamp") or not row.get("terminalId") \
		or row.get("refusal") or not row.get("agentKind"):
		return UNAVAILABLE
	if not caps.get("speak"):
		return "Voice unavailable."
	if not can_speak():
		return "Voice is muted."
	return ""


# Without voices on this PC, V and R only say how to get them.
func _needs_setup(event: InputEvent) -> bool:
	var hint: String = SETUP_HINTS.get(_session.link.voices.get("state"), "")
	if hint and not event.is_echo():
		_show(hint, 4)
	return not hint.is_empty()


func _broadcast_refusal(row: Dictionary) -> String:
	var caps: Dictionary = row.get("capabilities", {})
	var machine: Dictionary = _session.mirror.machines.get(row.get("machineId"), {})
	if row.is_empty() or row.get("helper") or row.get("parentKey") \
		or row.get("freshness") != "live" or not row.get("previewStamp") or not row.get("terminalId") \
		or row.get("refusal") or not row.get("agentKind"):
		return UNAVAILABLE
	if not machine.get("drive"):
		return "Drive permission required."
	if row.get("pendingPrompt") or row.get("attention") == "blocked":
		return "Resolve the prompt at the desk first."
	if not caps.get("dictate"):
		return DICTATION_HINTS.get(_session.link.voices.get("dictation_missing"), "Voice input unavailable.")
	return ""


func is_broadcast_key(key: InputEventKey) -> bool:
	return key.alt_pressed and not key.ctrl_pressed and not key.shift_pressed and not key.meta_pressed \
		and key.keycode == _session.comfort.keys["talk"]


func _broadcast_scope_label(room: int) -> String:
	if room >= 0 and room < Binder.ROOM_COUNT:
		var floor_idx := _binder.current_floor - 1
		if floor_idx >= 0 and floor_idx < _binder.floors.size():
			var label := str(_binder.floors[floor_idx].rooms[room])
			if not label.is_empty() and label != "Workspace":
				return Board._short(label, 24)
		if room < room_names.size() and not room_names[room].is_empty():
			return Board._short(room_names[room], 24)
		return "Room %d" % (room + 1)
	return "Floor %02d" % _binder.current_floor


func _agent_word(count: int) -> String:
	return "agent" if count == 1 else "agents"


func _listening_banner(seconds_left := 0) -> String:
	var countdown := " · %ds left" % seconds_left if seconds_left > 0 else ""
	if _local:
		return "●  %s listening%s" % [_label, countdown]
	if _broadcast:
		var count := _broadcast_targets.size()
		var total_skipped := _broadcast_excluded + _broadcast_dropped
		var skipped := " · %d skipped" % total_skipped if total_skipped > 0 else ""
		var shortcut := "Alt+" + _session.comfort.key_label("talk")
		return "●  %s · %d %s listening%s%s   ·   %s send   ·   Esc cancel" % [_broadcast_scope, count, _agent_word(count), skipped, countdown, shortcut]
	var shortcut := _session.comfort.key_label("talk")
	return "●  %s listening%s   ·   %s send   ·   Esc cancel" % [_label, countdown, shortcut]


func _on_countdown_changed(seconds_left: int) -> void:
	if mic.recording:
		_show(_listening_banner(seconds_left))


func _confirm_id() -> String:
	return ("replay-%d" if _replaying else "talk-%d") % _clip


func handle(event: InputEvent, gaze_key: String, room := -1) -> bool:
	var key := event as InputEventKey
	if not key or not key.pressed:
		return false
	if _local and (is_broadcast_key(key) or key.is_action_pressed("talk", true, true)):
		return true
	if is_broadcast_key(key):
		if _clip and not _sent:
			if _broadcast and mic.recording and not event.is_echo():
				_send()
			return true
		if not event.is_echo():
			_begin_broadcast(room)
		return true
	if key.get_modifiers_mask():
		return false
	if key.keycode == KEY_ESCAPE and _clip:
		if not event.is_echo():
			stop()
		return true
	if key.is_action_pressed("replay", true, true):
		if _replaying or (_clip and _sent):
			if not event.is_echo():
				stop()
			return true
		if _clip or _needs_setup(event):
			return true
		var row := _row(gaze_key)
		var machine: Dictionary = _session.mirror.machines.get(row.get("machineId"), {})
		if not _session.speech_supported() or not machine.get("speech", false):
			return false
		if not event.is_echo():
			var refused := _replay_refusal(row)
			if refused.is_empty():
				_begin_replay(gaze_key, row)
			else:
				_show(refused, 4)
		return true
	if not key.is_action_pressed("talk", true, true):
		return false
	if _clip and not _sent:
		if not _broadcast and mic.recording and not event.is_echo():
			_send()
		return true
	if _needs_setup(event):
		return true
	var row := _row(gaze_key)
	var machine: Dictionary = _session.mirror.machines.get(row.get("machineId"), {})
	if not _session.speech_supported() or not machine.get("speech", false):
		return false
	if not event.is_echo():
		var refused := _refusal(row)
		if refused.is_empty():
			_begin(gaze_key, row)
		elif not _clip:
			_show(refused, 4)
	return true


func local_take() -> bool:
	return _local


func recipient() -> String:
	return _label


func voice_status() -> String:
	# Leave desktop shortcut hints on the desktop.
	return _status.text.get_slice("   ·   ", 0) if _status.visible else ""


func reply_active() -> bool:
	return _submitting or _sent


func replay(key: String) -> String:
	var row := _row(key)
	var refusal: String = SETUP_HINTS.get(_session.link.voices.get("state"), _replay_refusal(row))
	if refusal:
		return refusal
	if _clip or not _session.has_input_focus or _session.desk_agent_key or not _stationary_source(key):
		return UNAVAILABLE
	_begin_replay(key, row)
	return "" if _replaying else UNAVAILABLE


func _stationary_source(key: String) -> Node3D:
	var source := _source_for(key)
	if not is_instance_valid(source) or not source.is_inside_tree() or source.is_queued_for_deletion():
		return null
	return null if _binder.stations[_binder.seating.location(key).y - 1].trip else source


func desk_identity(key: String) -> Array:
	var row := _row(key)
	if row.is_empty() or row.get("refusal") or not _binder.can_drive_machine(str(row.get("machineId", ""))):
		return []
	var identity := _binder.identity(key)
	var source := _stationary_source(key)
	if identity.is_empty() or not source:
		return []
	# The lounge can grant input while the laptop lid is still closed.
	var monitor := _binder.desk_for_agent(key).get_node_or_null("monitor_surface") as Node3D
	if not monitor or not monitor.is_visible_in_tree():
		return []
	return [identity, source.get_instance_id(), _agent_label(row), monitor.get_instance_id()]


func _local_refusal(key: String, row: Dictionary) -> String:
	var refusal: String = SETUP_HINTS.get(_session.link.voices.get("state"), _refusal(row))
	if refusal:
		return refusal
	if _local and not _status.is_visible_in_tree():
		return "Recording indicator hidden. Not sent."
	if not _session.has_input_focus or not _session.desk_agent_key.is_empty() or not _binder.can_drive_machine(str(row.machineId)):
		return UNAVAILABLE
	var source := _stationary_source(key)
	if not source or (_local and (not _actor or _actor.get_ref() != source or _label != _agent_label(row))):
		return UNAVAILABLE
	return ""


func begin_local(key: String) -> String:
	var row := _row(key)
	var refusal := _local_refusal(key, row)
	if refusal:
		return refusal
	if _binder.identity(key).is_empty() or (_clip and not _sent):
		return UNAVAILABLE
	_begin(key, row, true)
	return "" if _local else "Microphone unavailable. Check the recording indicator."


func finish_local() -> bool:
	if not _pending.is_empty() or not validate_local():
		return false
	if not mic.recording or mic.expired():
		stop("Recording interrupted. Not sent.")
		return false
	var wav := mic.finish()
	if not _local or wav.is_empty():
		stop("Recording too short. Not sent.")
		return false
	_pending = wav
	_set_actor_listening(false)
	_show("Send to %s?" % _label)
	return true


func validate_local() -> bool:
	if _local:
		_validate()
	return _local


func send_local() -> bool:
	if _pending.is_empty() or not validate_local():
		return false
	var wav := _pending
	_pending = PackedByteArray()
	_local = false
	_open_talk(_row(_key), _source_for(_key))
	if not _clip:
		return false
	_submit(wav)
	return true


func _agent_label(row: Dictionary) -> String:
	return Board.agent_label(row).replace("\n", " ").replace("\r", " ")


func _begin(key: String, row: Dictionary, local := false) -> void:
	stop()
	_local = local
	_label = _agent_label(row)
	_show(_listening_banner())
	mic.start()
	if not mic.recording:
		stop()
		return
	_key = key
	_live_key = key
	_stamp = row.previewStamp
	_unbound = row.get("target") == null
	_pane_identity = [row.get("machineId"), row.get("workspaceId"), row.get("paneId"), row.get("terminalId"), row.get("agentKind")]
	_identity = _binder.identity(key)
	_clip = SessionState.Link.next_clip()
	var source := _source_for(key) if not _identity.is_empty() else null
	if is_instance_valid(source):
		_actor = weakref(source)
		_set_actor_listening(true)
	if not local:
		_open_talk(row, source)
	engaged.emit(key)


func _open_talk(row: Dictionary, source: Node3D) -> void:
	var frame := {"v":1, "type":"talk.begin", "agent_key":_key, "stamp":_stamp, "clip_id":_clip}
	if can_speak() and is_instance_valid(source):
		speaker.roaming_source = weakref(source)
		_voice = _session.comfort.agent_voice(_key, row)
		frame.voice = _voice
	_session.link.send(frame)


func _begin_broadcast(room: int) -> void:
	if not _session.has_live_snapshot() or _binder.stale:
		_show(UNAVAILABLE, 4)
		return
	var in_room := room >= 0 and room < Binder.ROOM_COUNT
	var scope := _broadcast_scope_label(room)
	var start_desk := room * Binder.Seating.ROOM + 1 if in_room else 1
	var end_desk := start_desk + Binder.Seating.ROOM if in_room else _binder.stations.size() + 1
	var targets: Array[Dictionary] = []
	var reasons: Array[String] = []
	var seen_leads := 0
	for desk in range(start_desk, end_desk):
		var key := _binder.seating.occupant(_binder.current_floor, desk)
		if key.is_empty():
			continue
		var row := _row(key)
		if row.is_empty() or row.get("helper") or row.get("parentKey"):
			continue
		seen_leads += 1
		var refused := _broadcast_refusal(row)
		if not refused.is_empty():
			reasons.append(refused)
			continue
		targets.append({
			"key": key,
			"live_key": key,
			"stamp": row.previewStamp,
			"unbound": row.get("target") == null,
			"pane_identity": [row.get("machineId"), row.get("workspaceId"), row.get("paneId"), row.get("terminalId"), row.get("agentKind")],
			"identity": _binder.identity(key),
			"actor": null,
		})
	if seen_leads == 0:
		_show("No agents in %s." % scope if in_room else "No agents on this floor.", 4)
		return
	if targets.is_empty():
		var hint := "No available agents."
		var dictation_hint := ""
		for r: String in reasons:
			if r in DICTATION_HINTS.values() or r == "Voice input unavailable.":
				dictation_hint = r
				break
		if not dictation_hint.is_empty():
			hint = dictation_hint
		elif "Drive permission required." in reasons:
			hint = "Drive permission required."
		elif reasons.all(func(r: String) -> bool: return r == "Resolve the prompt at the desk first."):
			hint = "All agents here are waiting on a prompt."
		_show(hint, 4)
		return
	stop()
	_broadcast = true
	_broadcast_scope = scope
	_broadcast_floor = _binder.current_floor
	_broadcast_targets = targets
	_broadcast_excluded = reasons.size()
	_broadcast_dropped = 0
	_show(_listening_banner())
	mic.start()
	if not mic.recording:
		stop()
		return
	_clip = SessionState.Link.next_clip()
	var wire_targets: Array[Dictionary] = []
	for t: Dictionary in _broadcast_targets:
		var t_key: String = t.key
		var t_identity: Array = t.identity
		wire_targets.append({"agent_key": t_key, "stamp": t.stamp})
		var source := _source_for(t_key) if not t_identity.is_empty() else null
		if is_instance_valid(source):
			t.actor = weakref(source)
			_call_actor(t.actor, &"set_listening", true)
		engaged.emit(t_key)
	_session.link.send({"v": 1, "type": "broadcast.begin", "clip_id": _clip, "targets": wire_targets})


func _begin_replay(key: String, row: Dictionary) -> void:
	stop()
	var identity := _binder.identity(key)
	var source := _source_for(key) if not identity.is_empty() else null
	if not is_instance_valid(source):
		_show(UNAVAILABLE, 4)
		return
	_label = _agent_label(row)
	_key = key
	_live_key = key
	_stamp = row.previewStamp
	_unbound = false
	_pane_identity = [row.get("machineId"), row.get("workspaceId"), row.get("paneId"), row.get("terminalId"), row.get("agentKind")]
	_identity = identity
	_clip = SessionState.Link.next_clip()
	_replaying = true
	_sent = true
	_voice = _session.comfort.agent_voice(key, row)
	speaker.roaming_source = weakref(source)
	var shortcut := _session.comfort.key_label("replay")
	_show("Reading %s…   ·   %s or Esc stop" % [_label, shortcut])
	_session.link.send({
		"v": 1,
		"type": "speech.replay",
		"agent_key": key,
		"stamp": _stamp,
		"confirm_id": _confirm_id(),
		"voice": _voice,
	})
	engaged.emit(key)


func _call_actor(ref: Variant, method: StringName, value: Variant = null) -> void:
	var weak: WeakRef = ref if ref is WeakRef else null
	var actor: Node3D = weak.get_ref() if weak else null
	if is_instance_valid(actor) and actor.has_method(method):
		if value == null:
			actor.call(method)
		else:
			actor.call(method, value)


func _set_actor_listening(on: bool) -> void:
	_call_actor(_actor, &"set_listening", on)


func _acknowledge_actor() -> void:
	_call_actor(_actor, &"acknowledge_send")


func _set_actor_preparing(seconds: float) -> void:
	_call_actor(_actor, &"set_preparing", seconds)


func _take_state(row: Dictionary) -> Array:
	var finish: Dictionary = row.finish if row.get("finish") is Dictionary else {}
	return [row.get("attention"), finish.duplicate(true), row.get("changedAt")]


func _take_progressed(row: Dictionary) -> bool:
	var attention := str(row.get("attention", ""))
	if attention in ["working", "blocked", "offline", "invalid"]:
		return true
	if attention == "done" and _take_state(row) != _send_state:
		return true
	return false


func _source_for(key: String) -> Node3D:
	# Pin the actual actor, not a reusable desk or the current reticle.
	var place := _binder.seating.location(key)
	if place.y < 1 or place.y > _binder.stations.size():
		return null
	var station := _binder.stations[place.y - 1]
	return station.cues.actor if station.key == key else station.team.targets().get(key)


func _send() -> void:
	_validate()
	if not _clip:
		return
	if mic.expired():
		stop("Recording timed out. Not sent.")
		return
	var wav := mic.finish()
	if wav.is_empty():
		stop("Recording too short. Not sent.")
	else:
		_submit(wav)


func _submit(wav: PackedByteArray) -> void:
	_submitting = true
	_preparing = true
	if _broadcast:
		for t: Dictionary in _broadcast_targets:
			_call_actor(t.actor, &"set_listening", false)
			_call_actor(t.actor, &"acknowledge_send")
			_call_actor(t.actor, &"set_preparing", PREPARE_SUBMIT_SECONDS)
		_show("Transcribing for %s…   ·   Esc cancel" % _broadcast_scope)
	else:
		_send_state = _take_state(_row(_live_key))
		_set_actor_listening(false)
		_acknowledge_actor()
		_set_actor_preparing(PREPARE_SUBMIT_SECONDS)
		_show("Transcribing for %s…   ·   Esc cancel" % _label)
	_session.link.clip(_clip, wav)


func can_speak() -> bool:
	var prefs := _session.comfort
	return prefs.number("voice") > 0 and prefs.number("master") > 0


func _output_changed() -> void:
	if _sent and not can_speak():
		stop("" if _replaying else "Sent to %s" % _label)


func _source_lost() -> void:
	if not _submitting:
		stop()
		return
	_set_actor_preparing(0.0)
	_actor = null
	_voice = ""
	speaker.roaming_source = null


func _target_identity(key: String, off_floor: bool, expected := _identity) -> Array:
	if not off_floor:
		return _binder.identity(key)
	# The binder only exposes rendered desks. Check the original floor and
	# the entire helper/parent chain against the live roster instead.
	var place := _binder.seating.location(key)
	if _binder.stale or expected.is_empty() or place.x != expected[0].x:
		return []
	var result := [place]
	var lead := _binder.seating.lead_for(key)
	while true:
		var row := _row(key)
		result.append(_binder._agent_identity(key, row))
		if key == lead:
			break
		key = row.parentKey
	return result


func _validate_broadcast() -> void:
	var off_floor: bool = _submitting and _binder.current_floor != _broadcast_floor
	if off_floor:
		for t: Dictionary in _broadcast_targets:
			_call_actor(t.actor, &"set_preparing", 0.0)
			t.actor = null
	var kept: Array[Dictionary] = []
	var dropped_keys: Array[String] = []
	var can_promote := _submitting
	for t: Dictionary in _broadcast_targets:
		var live_key: String = t.live_key
		var expected: Array = t.identity
		var pane_id: Array = t.pane_identity
		var stamp: String = t.stamp
		var unbound: bool = t.unbound
		var row := _row(live_key)
		var promoted := false
		if row.is_empty() and can_promote and unbound:
			for candidate: Dictionary in _session.visible_agents().values():
				if candidate.get("freshness") != "live":
					continue
				if [candidate.get("machineId"), candidate.get("workspaceId"), candidate.get("paneId"),
					candidate.get("terminalId"), candidate.get("agentKind")] == pane_id:
					var next_key := str(candidate.get("key", ""))
					var next_identity := _target_identity(next_key, off_floor, expected)
					if next_identity.size() < 2 or expected.size() < 2 or next_identity.slice(2) != expected.slice(2):
						continue
					var next_place: Vector2i = next_identity[0]
					var prev_place: Vector2i = expected[0]
					if next_place.x != prev_place.x:
						continue
					var next_self: Array = next_identity[1]
					var prev_self: Array = expected[1]
					if next_self.slice(7) != prev_self.slice(7):
						continue
					row = candidate
					live_key = next_key
					expected = next_identity
					promoted = true
					break
		var refused := _broadcast_refusal(row)
		var same_pane := [row.get("machineId"), row.get("workspaceId"), row.get("paneId"), row.get("terminalId"), row.get("agentKind")] == pane_id
		var matches := _target_identity(live_key, off_floor, expected) == expected
		if can_promote and unbound and same_pane and row.get("previewStamp") and refused.is_empty() and matches:
			if row.previewStamp != stamp or promoted:
				stamp = row.previewStamp
				unbound = row.get("target") == null
				if promoted and not off_floor:
					var source := _source_for(live_key)
					if is_instance_valid(source):
						var prev_ref: WeakRef = t.actor if t.actor is WeakRef else null
						var prev: Node3D = prev_ref.get_ref() if prev_ref else null
						if prev != source:
							_call_actor(t.actor, &"set_preparing", 0.0)
						t.actor = weakref(source)
						if _preparing:
							_call_actor(t.actor, &"set_preparing", PREPARE_SUBMIT_SECONDS)
		if row.get("previewStamp") != stamp or not refused.is_empty() or not matches:
			_call_actor(t.actor, &"set_listening", false)
			_call_actor(t.actor, &"set_preparing", 0.0)
			t.actor = null
			dropped_keys.append(str(t.key))
		else:
			t.live_key = live_key
			t.identity = expected
			t.stamp = stamp
			t.unbound = unbound
			kept.append(t)
	_broadcast_targets = kept
	_broadcast_dropped += dropped_keys.size()
	if _broadcast_targets.is_empty():
		stop(UNAVAILABLE)
	elif not dropped_keys.is_empty():
		if not _submitting and _clip and _session.link.state == SessionState.Link.State.READY:
			for dropped_key: String in dropped_keys:
				_session.link.send({"v": 1, "type": "broadcast.drop", "clip_id": _clip, "agent_key": dropped_key})
		if mic.recording:
			_show(_listening_banner(mic.countdown_seconds()))


func _validate() -> void:
	if not _clip or not is_inside_tree():
		return
	if _broadcast:
		_validate_broadcast()
		return
	var off_floor: bool = _submitting and not _identity.is_empty() and _binder.current_floor != _identity[0].x
	if off_floor:
		_source_lost()
	var row := _row(_live_key)
	var promoted := false
	var can_promote := (_submitting or _sent) and _unbound
	if row.is_empty() and can_promote:
		for candidate: Dictionary in _session.visible_agents().values():
			if candidate.get("freshness") != "live":
				continue
			if [candidate.get("machineId"), candidate.get("workspaceId"), candidate.get("paneId"),
				candidate.get("terminalId"), candidate.get("agentKind")] == _pane_identity:
				var next_key := str(candidate.get("key", ""))
				var next_identity := _target_identity(next_key, off_floor)
				if next_identity.size() < 2 or _identity.size() < 2 or next_identity.slice(2) != _identity.slice(2):
					continue
				var next_place: Vector2i = next_identity[0]
				var prev_place: Vector2i = _identity[0]
				if next_place.x != prev_place.x:
					continue
				var next_self: Array = next_identity[1]
				var prev_self: Array = _identity[1]
				if next_self.slice(7) != prev_self.slice(7):
					continue
				row = candidate
				_live_key = next_key
				_identity = next_identity
				promoted = true
				break
	var refusal := ""
	if _local:
		refusal = _local_refusal(_key, row)
	else:
		refusal = _replay_refusal(row) if _replaying else _refusal(row)
	if _preparing and _take_progressed(row):
		_preparing = false
		_set_actor_preparing(0.0)
	var same_pane := [row.get("machineId"), row.get("workspaceId"), row.get("paneId"), row.get("terminalId"), row.get("agentKind")] == _pane_identity
	var matches := _target_identity(_live_key, off_floor) == _identity
	if can_promote and same_pane and row.get("previewStamp") and refusal.is_empty() and matches:
		if row.previewStamp != _stamp or promoted:
			_stamp = row.previewStamp
			_unbound = row.get("target") == null
			if promoted and not off_floor:
				var source := _source_for(_live_key)
				if is_instance_valid(source):
					var previous: Node3D = _actor.get_ref() if _actor else null
					if previous != source:
						_set_actor_preparing(0.0)
					_actor = weakref(source)
					if _preparing and _submitting:
						_set_actor_preparing(PREPARE_SUBMIT_SECONDS)
					elif _preparing and _sent and not _final and speaker.queue.is_empty() and not speaker.playing:
						_set_actor_preparing(PREPARE_AFTER_SEND_SECONDS)
					if not _voice.is_empty():
						speaker.roaming_source = weakref(source)
				elif not _voice.is_empty():
					stop(UNAVAILABLE)
					return
	if row.get("previewStamp") != _stamp or not refusal.is_empty() or not matches:
		stop(refusal if not refusal.is_empty() else UNAVAILABLE)


func _receive(frame: Dictionary) -> void:
	if not _clip or not is_inside_tree():
		return
	if frame.type == "link.state":
		_validate()
	elif _local:
		return
	elif frame.type == "voice.end" and frame.clip_id == _clip:
		if _broadcast:
			for t: Dictionary in _broadcast_targets:
				_call_actor(t.actor, &"set_preparing", 0.0)
			_clip = 0 # Delivery is complete. Local cleanup must not cancel it.
			if frame.error:
				stop(str(frame.error))
			else:
				var sent: int = frame.get("sent", _broadcast_targets.size())
				var remote_skipped: int = frame.get("skipped", _broadcast_dropped)
				var skipped := _broadcast_excluded + remote_skipped
				if skipped > 0:
					stop("Sent to %d %s · %d skipped" % [sent, _agent_word(sent), skipped])
				else:
					stop("Sent to %d %s · %s" % [sent, _agent_word(sent), _broadcast_scope])
		elif frame.error:
			stop(str(frame.error))
		else:
			_submitting = false
			_sent = true
			var keep_grace := _preparing and not _take_progressed(_row(_live_key))
			_preparing = keep_grace
			_set_actor_preparing(PREPARE_AFTER_SEND_SECONDS if keep_grace else 0.0)
			if _voice.is_empty() or not can_speak():
				_clip = 0 # Delivery is complete. Local cleanup must not cancel it.
				stop("Sent to %s" % _label, keep_grace)
			else:
				_show("Sent to %s   ·   Esc stop reply" % _label, 4)
	elif frame.type == "voice.reply.text" and _sent and frame.agent_key == _key and frame.confirm_id == _confirm_id():
		if not can_speak():
			stop()
		elif frame.get("error"):
			var err := str(frame.error)
			if _replaying:
				_ending = err if err.ends_with(".") else err + "."
			else:
				_ending = "Sent to %s. Voice unavailable." % _label
			# Let the audio that did arrive play out, then say why the rest is missing.
			if speaker.queue and speaker.queue[-1].id == frame.sentence_id:
				speaker.sentence(frame)
				if speaker.queue[-1].data.is_empty():
					speaker.queue.pop_back()
			if speaker.queue.is_empty():
				stop(_ending)
			else:
				_final = true
		else:
			_preparing = false
			# An empty frame ends the take, or with more only the early answer.
			_waiting = not frame.text and frame.get("more", false)
			if frame.text:
				speaker.sentence(frame)
				if _replaying:
					_show("%s replying   ·   %s or Esc stop" % [_label, _session.comfort.key_label("replay")])
				else:
					_show("%s replying   ·   Esc stop" % _label)
			_final = frame.final and not frame.get("more", false)


func update(roaming: bool, caption_space: float) -> void:
	_status.offset_bottom = -maxf(52.0, caption_space + 8.0)
	if _submitting and _session.focused_agent_key.is_empty():
		_status.visible = roaming
	elif not roaming and (_clip or _status.visible):
		stop()
	elif _final and speaker.queue.is_empty():
		stop(_ending)
	elif _waiting and _status.visible and _timeout.is_stopped() and speaker.queue.is_empty():
		# The final message shows the label again.
		_timeout.start(REPLY_LABEL_SECONDS)


func _show(text: String, seconds := 0.0) -> void:
	_status.text = text
	_status.add_theme_font_size_override("font_size", _session.comfort.number("caption_size"))
	_status.show()
	_timeout.stop()
	if seconds > 0:
		_timeout.start(seconds)


func stop(message := "", keep_preparing := false) -> void:
	var cancel := _clip != 0 and not _local
	_local = false
	_pending.clear()
	_clip = 0
	_submitting = false
	_preparing = false
	_sent = false
	_replaying = false
	_final = false
	_waiting = false
	_ending = ""
	_voice = ""
	_send_state = []
	_set_actor_listening(false)
	if not keep_preparing:
		_set_actor_preparing(0.0)
	_actor = null
	for t: Dictionary in _broadcast_targets:
		_call_actor(t.actor, &"set_listening", false)
		_call_actor(t.actor, &"set_preparing", 0.0)
	_broadcast = false
	_broadcast_scope = ""
	_broadcast_floor = 0
	_broadcast_targets = []
	_broadcast_excluded = 0
	_broadcast_dropped = 0
	mic.finish(true)
	speaker.interrupt()
	speaker.roaming_source = null
	_identity = []
	_live_key = ""
	_unbound = false
	_pane_identity = []
	_timeout.stop()
	_status.hide()
	if cancel and _session.link.state == SessionState.Link.State.READY:
		_session.link.send({"v":1, "type":"voice.cancel"})
	if not message.is_empty():
		_show(message, 4)


func _exit_tree() -> void:
	if _session:
		if _session.link.received.is_connected(_receive):
			_session.link.received.disconnect(_receive)
		if _session.link.pcm.is_connected(speaker.chunk):
			_session.link.pcm.disconnect(speaker.chunk)
		if _session.link.state_changed.is_connected(_validate):
			_session.link.state_changed.disconnect(_validate)
		if _session.comfort.changed.is_connected(_output_changed):
			_session.comfort.changed.disconnect(_output_changed)
	_set_actor_listening(false)
	_set_actor_preparing(0.0)
	_actor = null
	for t: Dictionary in _broadcast_targets:
		_call_actor(t.actor, &"set_listening", false)
		_call_actor(t.actor, &"set_preparing", 0.0)
	_broadcast_targets = []
	if _clip and not _local and _session.link.state == SessionState.Link.State.READY:
		_session.link.send({"v":1, "type":"voice.cancel"})
	_pending.clear()
	_local = false
	_clip = 0
