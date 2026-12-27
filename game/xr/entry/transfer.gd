extends RefCounted
## Godot selects multiview shaders before the main scene. Use a one-use local
## ticket, not a saved VR preference. Only the sender may authorize a host.

enum Result { WAIT, START, QUIT, FAILED }
const TIMEOUT_MS := 60000
const RUNTIME := "XR_RUNTIME_JSON"

class Processes extends RefCounted:
	func spawn(path: String, args: PackedStringArray) -> int:
		return OS.create_process(path, args)

	func running(pid: int) -> bool:
		return OS.is_process_running(pid)

	func kill(pid: int) -> void:
		OS.kill(pid)

var receiving := false
var presented := false
var host_retired := false
var active: bool:
	get: return not _ticket.is_empty()
var _ticket := ""
var _processes: Processes
var _child := -1
var _host := -1
var _deadline := 0


func _init(processes := Processes.new()) -> void:
	_processes = processes


func launch(manifest: String, editor := OS.has_feature("editor")) -> bool:
	if active:
		return false
	var id := Crypto.new().generate_random_bytes(16).hex_encode()
	var path := "user://handoff-" + id
	if DirAccess.make_dir_absolute(path) != OK:
		return false
	_ticket = path
	_deadline = Time.get_ticks_msec() + TIMEOUT_MS
	_host = -1
	host_retired = false
	var args := PackedStringArray()
	if editor:
		args.append_array(["--path", ProjectSettings.globalize_path("res://")])
	if manifest.is_empty():
		args.append_array(["--xr-mode", "off", "--"])
	else:
		args.append_array(["--xr-mode", "on", "--rendering-method", "mobile", "--", "--vr-path", "vr-arrival"])
	args.append_array(["--handoff", id])
	var had_runtime := OS.has_environment(RUNTIME)
	var runtime := OS.get_environment(RUNTIME)
	if not manifest.is_empty():
		OS.set_environment(RUNTIME, manifest)
	_child = _processes.spawn(OS.get_executable_path(), args)
	if had_runtime:
		OS.set_environment(RUNTIME, runtime)
	else:
		OS.unset_environment(RUNTIME)
	if _child <= 0:
		cancel()
		return false
	return true


func receive(args: PackedStringArray) -> bool:
	if active or args.size() < 2 or args[-2] != "--handoff":
		return false
	var id := args[-1]
	if id.length() != 32 or not id.is_valid_hex_number() or id[0] in ["+", "-"]:
		return false
	var path := "user://handoff-" + id
	if not DirAccess.dir_exists_absolute(path):
		return false
	_ticket = path
	receiving = true
	_deadline = Time.get_ticks_msec() + TIMEOUT_MS
	return true


func ready() -> void:
	if receiving and not presented:
		presented = DirAccess.make_dir_absolute(_ticket + "/ready") == OK


# Race the sender's atomic rename. If it already won, this process owns
# recovery too, even if OpenXR stopped between drawing and polling.
func withdraw() -> Result:
	if presented and DirAccess.dir_exists_absolute(_ticket + "/ready"):
		DirAccess.remove_absolute(_ticket + "/ready")
	var owns_host := DirAccess.dir_exists_absolute(_ticket + "/go")
	cancel()
	return Result.START if owns_host else Result.QUIT


func poll(stop_host: Callable, now := Time.get_ticks_msec()) -> Result:
	if not active:
		return Result.WAIT
	if receiving:
		if DirAccess.dir_exists_absolute(_ticket + "/go") or now >= _deadline or not DirAccess.dir_exists_absolute(_ticket):
			return withdraw()
		return Result.WAIT
	if now >= _deadline or not _processes.running(_child) or not DirAccess.dir_exists_absolute(_ticket):
		cancel()
		return Result.FAILED
	if not host_retired:
		if not DirAccess.dir_exists_absolute(_ticket + "/ready"):
			return Result.WAIT
		_host = stop_host.call()
		host_retired = true
	if _host > 0 and _processes.running(_host):
		return Result.WAIT
	if DirAccess.rename_absolute(_ticket + "/ready", _ticket + "/go") != OK:
		cancel()
		return Result.FAILED
	# The recipient now owns the ticket and the next companion.
	_ticket = ""
	_child = -1
	return Result.QUIT


func cancel() -> void:
	if not active:
		return
	if _child > 0 and _processes.running(_child):
		_processes.kill(_child)
	# Only after bye: rollback must not restart beside a retiring companion.
	if _host > 0 and _processes.running(_host):
		_processes.kill(_host)
	for path: String in [_ticket + "/ready", _ticket + "/go", _ticket]:
		if DirAccess.dir_exists_absolute(path):
			DirAccess.remove_absolute(path)
	_ticket = ""
	_child = -1
	receiving = false
	presented = false
