extends RefCounted

# Only short, read-only probes use pipes. Never put the dashboard or server here.
var _probe: Dictionary
var _output := PackedByteArray()
var _dashboard := -1


func ticks() -> int:
	return Time.get_ticks_msec()


func runtime_dir() -> String:
	return OS.get_environment("XDG_RUNTIME_DIR")


func native_prefix() -> String:
	for prefix: String in ["/usr/local", "/usr"]:
		if FileAccess.file_exists(prefix.path_join("bin/wivrn-server")):
			return prefix
	return ""


func launch(program: String, arguments: PackedStringArray) -> bool:
	# A second request can arrive while the first dashboard is still starting.
	if _dashboard > 0 and OS.is_process_running(_dashboard):
		return true
	_dashboard = OS.create_process(program, arguments)
	return _dashboard > 0


func query(program: String, arguments: PackedStringArray) -> void:
	_output.clear()
	_probe = OS.execute_with_pipe(program, arguments, false)


func poll() -> Dictionary:
	if _probe.is_empty():
		return { "code": -1, "out": "" }
	var pid: int = _probe.pid
	var running := OS.is_process_running(pid)
	# Drain both pipes while the child runs so it can't stall on a full pipe.
	var pipe: FileAccess = _probe.stdio
	var errors: FileAccess = _probe.stderr
	var available := pipe.get_length()
	if _output.size() + available > 16384:
		cancel()
		return { "code": -1, "out": "" }
	if available > 0:
		_output.append_array(pipe.get_buffer(available))
	if errors.get_length() > 0:
		errors.get_buffer(8192)
	if running:
		return {}
	_probe.clear()
	return { "code": OS.get_process_exit_code(pid), "out": _output.get_string_from_utf8().strip_edges() }


func cancel() -> void:
	if not _probe.is_empty():
		var pid: int = _probe.pid
		if OS.is_process_running(pid):
			OS.kill(pid)
		_probe.clear()
