extends RefCounted

# Only short, read-only probes use pipes. Never put the dashboard or server here.
var _probe: Dictionary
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
	_probe = OS.execute_with_pipe(program, arguments, false)


func poll() -> Dictionary:
	if _probe.is_empty():
		return { "code": -1, "out": "" }
	var pid: int = _probe.pid
	if OS.is_process_running(pid):
		return {}
	var pipe: FileAccess = _probe.stdio
	var output := pipe.get_buffer(8192).get_string_from_utf8().strip_edges()
	_probe.clear()
	return { "code": OS.get_process_exit_code(pid), "out": output }


func cancel() -> void:
	if not _probe.is_empty():
		var pid: int = _probe.pid
		if OS.is_process_running(pid):
			OS.kill(pid)
		_probe.clear()
