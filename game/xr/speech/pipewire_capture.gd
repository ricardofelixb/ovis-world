extends RefCounted
## One push-to-talk stream. The worker owns both children, including their
## kill/waitpid. No device probe, process launch or live join on an XR frame.

const Mic = preload("res://core/voice/mic.gd")
const ROUTING := {
	"node.dont-fallback": true,
	"node.dont-reconnect": true,
	"node.dont-move": true,
	"node.follow-default-target": false,
}
const TIMEOUT_MS := 1500
const MAX_GRAPH_BYTES := 256 * 1024

enum Request { HOLD, RELEASE, CANCEL }

# pw-dump enumerates optional node parameters even though we only use the
# graph. Accept only complete ProcessLatency ENOENT reports, never PCM errors.
var _missing_latency := RegEx.create_from_string(
	r"\A(?:\[E\]\[[0-9:.]+\] default +\| \[ *pw-dump\.c: *[0-9]+ on_core_error\(\)\] " +
	r"error id:[0-9]+ seq:-?[0-9]+ res:-2 \(No such file or directory\): " +
	r"enum params id:16 \(Spa:Enum:ParamId:ProcessLatency\) failed\n)+\z")

var _launch: Callable
var _worker := Thread.new()
var _mutex := Mutex.new()
var _request := Request.CANCEL
var _heartbeat := 0
var _pending := PackedByteArray()


func _init(launch: Callable) -> void:
	_launch = launch


func start() -> bool:
	if _worker.is_alive():
		return false
	if _worker.is_started():
		_worker.wait_to_finish()
	_request = Request.HOLD
	_heartbeat = Time.get_ticks_msec()
	return _worker.start(_run) == OK


# Release is latched. A second press cannot extend or confirm the old take.
func poll(mic: Mic, held: bool) -> Error:
	var done := not _worker.is_alive()
	if done and not _worker.wait_to_finish():
		return FAILED
	_mutex.lock()
	_heartbeat = Time.get_ticks_msec()
	if not held and _request == Request.HOLD:
		_request = Request.RELEASE
	var bytes := _pending
	_pending = PackedByteArray()
	_mutex.unlock()
	if not mic.feed_pcm(bytes):
		return FAILED
	return OK if done else ERR_BUSY


func cancel() -> void:
	_mutex.lock()
	_request = Request.CANCEL
	_pending = PackedByteArray()
	_mutex.unlock()


func shutdown() -> void:
	cancel()
	if _worker.is_started():
		_worker.wait_to_finish()


func _requested() -> Request:
	_mutex.lock()
	var request := _request if Time.get_ticks_msec() - _heartbeat < TIMEOUT_MS else Request.CANCEL
	_mutex.unlock()
	return request


# pw-dump --raw --monitor emits one JSON array per line. The first is a
# snapshot; subsequent lines are deltas (including info:null on removal).
class Route:
	var source := 0
	var sink := 0
	var source_id := 0
	var sink_id := 0
	var running := false
	var partial := PackedByteArray()

	func read(pipe: FileAccess) -> bool:
		var size := pipe.get_length()
		if size == 0:
			return true
		if partial.size() + size > MAX_GRAPH_BYTES:
			return false
		partial.append_array(pipe.get_buffer(size))
		if pipe.get_error() != OK:
			return false
		var end := partial.find(10)
		while end >= 0:
			var json := JSON.new()
			if json.parse(partial.slice(0, end).get_string_from_utf8()) != OK or not json.data is Array:
				return false
			var nodes: Array = json.data
			if not _update(nodes):
				return false
			partial = partial.slice(end + 1)
			end = partial.find(10)
		return true

	# pw-dump encodes IDs and serials as JSON numbers. Reject anything
	# that would require rounding or could denote a default/unset target.
	func _number(value: Variant) -> int:
		if not value is float:
			return 0
		var number: float = value
		return int(number) if number >= 1 and number < 4294967295 and int(number) == number else 0

	func _update(nodes: Array) -> bool:
		var seen: Array[String] = []
		for entry: Variant in nodes:
			if not entry is Dictionary:
				return false
			var node: Dictionary = entry
			var id := _number(node.get("id"))
			if not id:
				return false
			# wivrn.* also matches port paths. Removals omit the type and
			# name, so check the pinned IDs before skipping unrelated entries.
			var pinned := id == source_id or id == sink_id
			if node.get("type") != "PipeWire:Interface:Node":
				if pinned:
					return false
				continue
			if not node.get("info") is Dictionary:
				return false
			var info: Dictionary = node.info
			if not info.get("props") is Dictionary:
				return false
			var props: Dictionary = info.props
			var device := str(props.get("node.name"))
			if not pinned and device not in ["wivrn.source", "wivrn.sink"]:
				continue
			var serial := _number(props.get("object.serial"))
			if not serial or info.get("state") not in ["running", "idle", "suspended"] or device in seen:
				return false
			seen.append(device)
			match device:
				"wivrn.source":
					if props.get("media.class") != "Audio/Source" or (source and (source != serial or source_id != id)):
						return false
					# An idle source may wake when pw-record links. Once
					# streaming, even a transient suspension loses the take.
					if running and info.state != "running":
						return false
					source_id = id
					source = serial
					running = info.state == "running"
				"wivrn.sink":
					if props.get("media.class") != "Audio/Sink" or (sink and (sink != serial or sink_id != id)):
						return false
					sink_id = id
					sink = serial
				_: return false
		return source > 0 and sink > 0 and source != sink and source_id != sink_id


func _run() -> bool:
	# libpipewire applies stream.rules, PIPEWIRE_NODE and PIPEWIRE_PROPS
	# after --target. Share only the launcher socket and stock client config.
	# The private runtime has no session bus. Ignore only mod.rt's optional
	# realtime scheduling diagnostics, not graph or stream errors.
	var environment := PackedStringArray(["-i", "XDG_RUNTIME_DIR=" + OS.get_environment("XDG_RUNTIME_DIR"),
		"PIPEWIRE_CONFIG_DIR=/usr/share/pipewire", "PIPEWIRE_DEBUG=mod.rt:0"])
	var monitor: Dictionary = _launch.call("/usr/bin/env", environment + PackedStringArray([
		"/usr/bin/pw-dump", "--monitor", "--raw", "--no-colors", "wivrn.*"]), false)
	var route := Route.new()
	var deadline := Time.get_ticks_msec() + TIMEOUT_MS
	var success := false
	while _requested() == Request.HOLD and Time.get_ticks_msec() < deadline and _healthy(monitor, _missing_latency):
		var pipe: FileAccess = monitor.stdio
		if not route.read(pipe):
			break
		if route.source and route.partial.is_empty() and _requested() == Request.HOLD:
			var recorder: Dictionary = _launch.call("/usr/bin/env", environment + PackedStringArray([
				"/usr/bin/stdbuf", "-o0", "/usr/bin/pw-record", "--target", str(route.source), "--properties", JSON.stringify(ROUTING),
				"--raw", "--rate", str(Mic.RATE), "--channels", "1", "--format", "s16", "--sample-count", str(Mic.LIMIT), "-"]), false)
			success = _record(route, monitor, recorder)
			_stop(recorder)
			break
		OS.delay_msec(4)
	_stop(monitor)
	return success


func _record(route: Route, monitor: Dictionary, recorder: Dictionary) -> bool:
	var graph: FileAccess = monitor.stdio
	var last := Time.get_ticks_msec()
	var deadline := last + Mic.MAX_SECONDS * 1000
	var total := 0
	while _healthy(recorder) and _healthy(monitor, _missing_latency):
		var request := _requested()
		var now := Time.get_ticks_msec()
		if request == Request.CANCEL or now >= deadline or now - last >= TIMEOUT_MS or not route.read(graph):
			return false
		var pipe: FileAccess = recorder.stdio
		var size := pipe.get_length()
		if size:
			total += size
			if size % 2 or total >= Mic.LIMIT * 2:
				return false
			var bytes := pipe.get_buffer(size)
			if bytes.size() != size or pipe.get_error() != OK:
				return false
			_mutex.lock()
			var accept := _request != Request.CANCEL and _pending.size() + size <= 65536
			if accept:
				_pending.append_array(bytes)
			_mutex.unlock()
			if not accept:
				return false
			last = now
		if request == Request.RELEASE:
			return total > 0 and route.running and route.partial.is_empty() and not graph.get_length() \
				and _healthy(recorder) and _healthy(monitor, _missing_latency)
		OS.delay_msec(4)
	return false


# pw-record can exit successfully after a stream error. Even an exit code
# of zero or diagnostics alongside valid PCM invalidate the whole take.
func _healthy(child: Dictionary, allowed: RegEx = null) -> bool:
	if child.is_empty():
		return false
	var pid: int = child.pid
	if not OS.is_process_running(pid):
		return false
	var errors: FileAccess = child.stderr
	var size := errors.get_length()
	if size == 0:
		return true
	if not allowed or size < 0 or size > 8192:
		return false
	var bytes := errors.get_buffer(size)
	return bytes.size() == size and errors.get_error() == OK and not bytes.has(0) \
		and allowed.search(bytes.get_string_from_ascii()) != null


func _stop(child: Dictionary) -> void:
	if child.is_empty():
		return
	var pid: int = child.pid
	if OS.is_process_running(pid):
		OS.kill(pid)
	child.clear()
