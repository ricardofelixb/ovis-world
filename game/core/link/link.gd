extends RefCounted

signal state_changed
signal pcm(packet: PackedByteArray)
## Part of an open file, with its 16-byte header.
signal file_chunk(packet: PackedByteArray)
signal terminal_image(image_key: int, image: Image)
signal received(frame: Dictionary)

const TerminalView = preload("res://core/terminal/terminal_view.gd")
const PaneFoley = preload("res://core/audio/pane_foley.gd")
const ASYNC_PARSE_BYTES := 4096
const STALL_MS := 1000

enum State { STARTING, CONNECTING, READY, RECONNECTING, INCOMPATIBLE, STOPPED }

class _ParseJob extends RefCounted:
	var raw: PackedByteArray
	var parsed: Variant
	var task_id := -1
	var image_key := -1
	var as_is := false

var state := State.STOPPED:
	set(value):
		if value != state:
			state = value
			state_changed.emit()
var mirror := preload("res://core/mirror/mirror.gd").new()
var host_state := ""
## This companion's last voices.status, empty until it sends one.
var voices := {}:
	get: return voices if state == State.READY else {}
var _peer: WebSocketPeer
var _token := ""
var _beat := 0
var _last_seen := 0
var _polled := 0
var _parse_queue: Array[_ParseJob] = []
var _dispose_tasks := PackedInt64Array()
static var _clip_serial := 0


# One binary stream ID space for seated dictation, image paste, gaze talk and files.
static func next_clip() -> int:
	_clip_serial += 1
	return _clip_serial


func status() -> String:
	match state:
		State.INCOMPATIBLE: return "Update Ovis World"
		State.RECONNECTING: return "Reconnecting"
		State.READY: return host_state
		State.STOPPED: return "Stopped"
	return "Connecting"


func connect_local(port: int, token: String) -> void:
	_flush_tasks()
	_peer = WebSocketPeer.new()
	_peer.inbound_buffer_size = 8388608
	_peer.outbound_buffer_size = 16 * 1024 * 1024 + 65536
	_token = token
	_last_seen = Time.get_ticks_msec()
	_polled = _last_seen
	mirror.needs_snapshot = true
	host_state = ""
	voices = {}
	state = State.CONNECTING
	if _peer.connect_to_url("ws://127.0.0.1:%d" % port) != OK:
		state = State.RECONNECTING


func send(frame: Dictionary) -> void:
	if _peer.send_text(JSON.stringify(frame)) != OK:
		state = State.RECONNECTING


func clip(id: int, wav: PackedByteArray) -> void:
	_send_clip(id, 1, wav)


func image_paste(id: int, png: PackedByteArray) -> void:
	_send_clip(id, 4, png)


func _send_clip(id: int, format: int, data: PackedByteArray) -> void:
	var packet := PackedByteArray()
	packet.resize(16)
	packet.encode_u32(0, 1)
	packet.encode_u32(4, id)
	packet.encode_u32(8, 0)
	packet.encode_u32(12, format)
	packet.append_array(data)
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
		"voices.status": voices = frame
	received.emit(frame)
	return {}


static func _prepare_frame(message: Dictionary) -> void:
	if message.get("v") != 1:
		return
	var kind: String = str(message.get("type", ""))
	if kind == "desk.terminal.grid" or kind == "desk.terminal.rows":
		TerminalView.compile_frame(message)
		PaneFoley.hash_frame(message)


static func _parse_worker(job: _ParseJob) -> void:
	if job.image_key >= 0:
		var w := job.raw.decode_u32(16)
		var h := job.raw.decode_u32(20)
		var codec := job.raw.decode_u32(24)
		var rgba := job.raw.slice(28)
		job.raw = PackedByteArray()
		if codec == 1:
			rgba = rgba.decompress(w * h * 4, FileAccess.COMPRESSION_DEFLATE)
		if rgba.size() == w * h * 4:
			job.parsed = Image.create_from_data(w, h, false, Image.FORMAT_RGBA8, rgba)
		return
	var frame: Variant = JSON.parse_string(job.raw.get_string_from_utf8())
	job.raw = PackedByteArray()
	if frame is Dictionary:
		var message: Dictionary = frame
		_prepare_frame(message)
		job.parsed = message


static func _dispose_worker(frame: Dictionary) -> void:
	frame.clear()


func _reap_disposals() -> void:
	var kept := PackedInt64Array()
	for task_id in _dispose_tasks:
		if WorkerThreadPool.is_task_completed(task_id):
			WorkerThreadPool.wait_for_task_completion(task_id)
		else:
			kept.append(task_id)
	_dispose_tasks = kept


func _deliver(message: Dictionary, now: int, async_dispose: bool) -> void:
	_last_seen = now
	var response := receive(message)
	if _peer and not response.is_empty():
		send(response)
	if async_dispose:
		var kind: String = str(message.get("type", ""))
		if kind == "desk.terminal.grid" or kind == "desk.terminal.rows":
			_dispose_tasks.append(WorkerThreadPool.add_task(_dispose_worker.bind(message)))


static func _is_terminal_frame(text: String) -> bool:
	return text.contains('"desk.terminal.rows"') or text.contains('"desk.terminal.grid"')


func _pass_on(packet: PackedByteArray) -> void:
	if state == State.READY:
		(pcm if packet.decode_u32(12) == 2 else file_chunk).emit(packet)


func poll() -> void:
	_reap_disposals()
	_peer.poll()
	var now := Time.get_ticks_msec()
	# While our own frame stalls, as when shaders first compile, the peer isn't silent.
	_last_seen += maxi(0, now - _polled - STALL_MS)
	_polled = now
	if _peer.get_ready_state() == WebSocketPeer.STATE_OPEN and not _token.is_empty():
		send({"v": 1, "type": "hello", "major": 1, "minor": 0, "protocol": "ovis-world-ipc",
			"game_version": ProjectSettings.get_setting("application/config/version", "dev"), "token": _token})
		_token = ""
	# Deliver completed off-thread parses first to preserve strict FIFO order.
	while not _parse_queue.is_empty():
		var done_job := _parse_queue[0]
		if not done_job.as_is and not WorkerThreadPool.is_task_completed(done_job.task_id):
			break
		_parse_queue.pop_front()
		if done_job.as_is:
			_pass_on(done_job.raw)
			if not _peer:
				return
			continue
		WorkerThreadPool.wait_for_task_completion(done_job.task_id)
		var parsed: Variant = done_job.parsed
		done_job.parsed = null
		if parsed is Image:
			terminal_image.emit(done_job.image_key, parsed)
		elif parsed is Dictionary:
			var parsed_dict: Dictionary = parsed
			_deliver(parsed_dict, now, true)
		if not _peer:
			return
	while _peer.get_available_packet_count() > 0:
		var packet := _peer.get_packet()
		var image_key := -1
		if not _peer.was_string_packet():
			if state != State.READY or packet.size() < 16 or packet.decode_u32(0) != 1:
				continue
			var format := packet.decode_u32(12)
			if format == 2 or format == 5:
				_last_seen = now
				# Audio must follow its sentence header and file bytes their frames, even behind a terminal parse.
				if _parse_queue.is_empty():
					_pass_on(packet)
				else:
					var waiting := _ParseJob.new()
					waiting.raw = packet
					waiting.as_is = true
					_parse_queue.append(waiting)
				if not _peer:
					return
				continue
			if format != 3 or packet.size() <= 28 or packet.size() > 6 * 1024 * 1024 or packet.decode_u32(8) != 0:
				continue
			var w := packet.decode_u32(16)
			var h := packet.decode_u32(20)
			var codec := packet.decode_u32(24)
			if w < 1 or w > 4096 or h < 1 or h > 4096 or codec > 1 or (codec == 0 and packet.size() != 28 + w * h * 4):
				continue
			image_key = packet.decode_u32(4)
		elif _parse_queue.is_empty() and packet.size() < ASYNC_PARSE_BYTES:
			var text := packet.get_string_from_utf8()
			if not _is_terminal_frame(text):
				var frame: Variant = JSON.parse_string(text)
				if frame is Dictionary:
					var frame_dict: Dictionary = frame
					_prepare_frame(frame_dict)
					_deliver(frame_dict, now, false)
					if not _peer:
						return
				continue
		_last_seen = now
		var job := _ParseJob.new()
		job.raw = packet
		job.image_key = image_key
		job.task_id = WorkerThreadPool.add_task(_parse_worker.bind(job))
		_parse_queue.append(job)
	if state == State.INCOMPATIBLE:
		return
	if _peer.get_ready_state() == WebSocketPeer.STATE_CLOSED or now - _last_seen > 4000:
		state = State.RECONNECTING
	elif state == State.READY and now >= _beat:
		send({"v": 1, "type": "heartbeat"})
		_beat = now + 1000


func _flush_tasks() -> void:
	for job in _parse_queue:
		if job.task_id >= 0:
			WorkerThreadPool.wait_for_task_completion(job.task_id)
		job.parsed = null
	_parse_queue.clear()
	for task_id in _dispose_tasks:
		WorkerThreadPool.wait_for_task_completion(task_id)
	_dispose_tasks.clear()


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		for job in _parse_queue:
			if job.task_id >= 0:
				WorkerThreadPool.wait_for_task_completion(job.task_id)
			job.parsed = null
		_parse_queue.clear()
		for task_id in _dispose_tasks:
			WorkerThreadPool.wait_for_task_completion(task_id)
		_dispose_tasks.clear()


func stop() -> void:
	_flush_tasks()
	if _peer and _peer.get_ready_state() == WebSocketPeer.STATE_OPEN:
		if state == State.READY:
			send({"v": 1, "type": "bye"})
		_peer.poll()
		_peer.close()
	_peer = null
	_token = ""
	state = State.STOPPED
