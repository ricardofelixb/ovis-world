extends RefCounted

signal state_changed
signal pcm(packet: PackedByteArray)
signal received(frame: Dictionary)

enum State { STARTING, CONNECTING, READY, RECONNECTING, INCOMPATIBLE, STOPPED }

var state := State.STOPPED:
	set(value):
		if value != state:
			state = value
			state_changed.emit()
var mirror := preload("res://core/mirror/mirror.gd").new()
var host_state := ""
var _peer: WebSocketPeer
var _token := ""
var _beat := 0
var _last_seen := 0


func status() -> String:
	match state:
		State.INCOMPATIBLE: return "Update Ovis World"
		State.RECONNECTING: return "Reconnecting"
		State.READY: return host_state
		State.STOPPED: return "Stopped"
	return "Connecting"


func connect_local(port: int, token: String) -> void:
	_peer = WebSocketPeer.new()
	_peer.inbound_buffer_size = 4194304
	_peer.outbound_buffer_size = 2097152
	_token = token
	_last_seen = Time.get_ticks_msec()
	mirror.needs_snapshot = true
	host_state = ""
	state = State.CONNECTING
	if _peer.connect_to_url("ws://127.0.0.1:%d" % port) != OK:
		state = State.RECONNECTING


func send(frame: Dictionary) -> void:
	if _peer.send_text(JSON.stringify(frame)) != OK:
		state = State.RECONNECTING


func clip(id: int, wav: PackedByteArray) -> void:
	var packet := PackedByteArray()
	packet.resize(16)
	packet.encode_u32(0, 1)
	packet.encode_u32(4, id)
	packet.encode_u32(12, 1)
	packet.append_array(wav)
	if _peer.send(packet) != OK:
		state = State.RECONNECTING


func receive(frame: Dictionary) -> Dictionary:
	if frame.get("v") != 1 or frame.get("type") == "incompatible":
		state = State.INCOMPATIBLE
		return {}
	match frame.get("type"):
		"welcome":
			state = State.READY if frame.get("major") == 1 and frame.get("protocol") == "ovis-world-ipc" else State.INCOMPATIBLE
		"world.snapshot", "world.patch":
			if not mirror.apply(frame):
				return {"v": 1, "type": "world.resync"}
		"link.state": host_state = str(frame.state)
	received.emit(frame)
	return {}


func poll() -> void:
	_peer.poll()
	var now := Time.get_ticks_msec()
	if _peer.get_ready_state() == WebSocketPeer.STATE_OPEN and not _token.is_empty():
		send({"v": 1, "type": "hello", "major": 1, "minor": 0, "protocol": "ovis-world-ipc",
			"game_version": ProjectSettings.get_setting("application/config/version", "dev"), "token": _token})
		_token = ""
	while _peer.get_available_packet_count() > 0:
		var packet := _peer.get_packet()
		if not _peer.was_string_packet():
			if state == State.READY:
				pcm.emit(packet)
			continue
		var frame: Variant = JSON.parse_string(packet.get_string_from_utf8())
		if frame is Dictionary:
			_last_seen = now
			var message: Dictionary = frame
			var response := receive(message)
			if not response.is_empty():
				send(response)
	if state == State.INCOMPATIBLE:
		return
	if _peer.get_ready_state() == WebSocketPeer.STATE_CLOSED or now - _last_seen > 4000:
		state = State.RECONNECTING
	elif state == State.READY and now >= _beat:
		send({"v": 1, "type": "heartbeat"})
		_beat = now + 1000


func stop() -> void:
	if _peer and _peer.get_ready_state() == WebSocketPeer.STATE_OPEN:
		if state == State.READY:
			send({"v": 1, "type": "bye"})
		_peer.poll()
		_peer.close()
	_peer = null
	_token = ""
	state = State.STOPPED
