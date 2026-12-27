extends Node

signal progress(message: String)
signal connected(manifest: String)
signal failed(message: String)

const APP := "io.github.wivrn.wivrn"
const BUS := "io.github.wivrn.Server"
const BUS_ARGS := ["--user", "--auto-start=no", "--timeout=2"]
const STARTUP_MS := 15000
const PAIRING_MS := 120000
const POLL_MS := 500

enum Step { IDLE, OWNER, FLATPAK, LINK, RECHECK, WAIT, STATUS, SOCKETS, CONFIRM }

var host := preload("res://xr/entry/wivrn_host.gd").new()
var _step := Step.IDLE
var _deadline := 0
var _starting_until := 0
var _manifest := ""
var _native := ""
var _linked_library := ""
var _server_running := false
var _next_poll := 0
var _pairing := false


func _ready() -> void:
	set_process(false)


func begin() -> void:
	if _step != Step.IDLE:
		return
	_deadline = host.ticks() + STARTUP_MS
	set_process(true)
	_pairing = false
	_check_owner(Step.OWNER)
	progress.emit("Checking WiVRn…")


func cancel() -> void:
	_step = Step.IDLE
	set_process(false)
	host.cancel()


func _exit_tree() -> void:
	cancel()


func _fail(message: String) -> void:
	cancel()
	failed.emit(message)


func _check_owner(step: Step) -> void:
	_step = step
	host.query("busctl", BUS_ARGS + ["call", "org.freedesktop.DBus", "/org/freedesktop/DBus",
		"org.freedesktop.DBus", "NameHasOwner", "s", BUS])


func _check_runtime(prefix: String) -> void:
	var directory := prefix.path_join("share/openxr/1")
	_manifest = directory.path_join("openxr_wivrn.x86_64.json")
	if not FileAccess.file_exists(_manifest):
		_manifest = directory.path_join("openxr_wivrn.json")
	_linked_library = _library_path()
	if not _installed_library(prefix):
		_fail("WiVRn's OpenXR runtime is missing or invalid. Repair WiVRn and retry.")
		return
	# The Linux export is x86_64. Resolve dependencies with the host loader,
	# not ldd in the sandbox. --list does not start the runtime.
	_step = Step.LINK
	host.query("/lib64/ld-linux-x86-64.so.2", ["--list", _linked_library])


func _library_path() -> String:
	var file := FileAccess.open(_manifest, FileAccess.READ)
	if not file or file.get_length() > 16384:
		return ""
	var data: Variant = JSON.parse_string(file.get_as_text())
	if not data is Dictionary:
		return ""
	var manifest: Dictionary = data
	if manifest.get("file_format_version") != "1.0.0" or not manifest.get("runtime") is Dictionary:
		return ""
	var runtime: Dictionary = manifest.runtime
	if not runtime.get("library_path") is String:
		return ""
	var path: String = runtime.get("library_path")
	if path.is_relative_path():
		path = _manifest.get_base_dir().path_join(path)
	return path.simplify_path()


func _installed_library(prefix: String) -> bool:
	for lib: String in ["lib", "lib64", "lib/x86_64-linux-gnu"]:
		var installed := prefix.path_join(lib + "/wivrn/libopenxr_wivrn.so")
		if _linked_library == installed:
			return FileAccess.file_exists(installed)
	return false


func _start_dashboard() -> void:
	# Cancellation can leave a launch in flight. WiVRn keeps the window open
	# even on server failure, so only reuse it during the original startup.
	if host.ticks() < _starting_until and host.dashboard_running():
		_deadline = _starting_until
	elif not _spawn_dashboard():
		_fail("Can't open the WiVRn dashboard. Start WiVRn and retry.")
		return
	_starting_until = _deadline
	_status(Step.STATUS)
	progress.emit("Starting WiVRn…")


func _spawn_dashboard() -> bool:
	# The 26.11 dashboard forwards its arguments to wivrn-server and handles
	# first-run pairing. Never use wivrnctl pair or fetch all D-Bus properties.
	var args := PackedStringArray(["--no-manage-active-runtime"])
	if _native.is_empty():
		return host.launch("flatpak", PackedStringArray(["run", APP]) + args)
	var dashboard := _native.path_join("bin/wivrn-dashboard")
	return FileAccess.file_exists(dashboard) and host.launch(dashboard, args)


func _status(step: Step) -> void:
	_step = step
	# WiVRn 26.11 sets HeadsetConnected on TCP accept during reconnect.
	# ClientTab clears on disconnect and is sent after the headset info packet.
	host.query("busctl", BUS_ARGS + ["get-property", BUS, "/io/github/wivrn/Server", BUS,
		"SessionRunning", "HeadsetConnected", "ClientTab"])


func _ready_headset(output: String) -> bool:
	var values := output.split("\n")
	return values.size() == 3 and values[0] == "b true" and values[1] == "b true" \
		and values[2].begins_with('s "') and values[2].ends_with('"') and values[2].length() > 4


func _check_sockets() -> void:
	var directory := host.runtime_dir()
	if not directory.begins_with("/"):
		_fail("WiVRn needs a desktop session with XDG_RUNTIME_DIR.")
		return
	# Godot FileAccess.file_exists excludes Unix sockets. Check the file type
	# without opening an XR or audio connection.
	var args := PackedStringArray(["-L", "--format=%f", "--", directory.path_join("wivrn/comp_ipc")])
	if _native.is_empty():
		args.append(directory.path_join("pipewire-0"))
	_step = Step.SOCKETS
	host.query("stat", args)


func _sockets_ready(output: String) -> bool:
	var modes := output.split("\n")
	if modes.size() != (2 if _native.is_empty() else 1):
		return false
	for mode in modes:
		if (mode.hex_to_int() & 0xf000) != 0xc000:
			return false
	return true


func _process(_delta: float) -> void:
	var now := host.ticks()
	if now >= _deadline:
		if _pairing:
			_fail("No headset connected. Check pairing in the WiVRn dashboard and retry.")
		else:
			_fail("WiVRn didn't respond. Check the dashboard and retry.")
		return
	if _step == Step.WAIT:
		if now < _next_poll:
			return
		_status(Step.STATUS)
	var result := host.poll()
	if not result.is_empty():
		var ok: bool = result.code == 0
		var output: String = result.out
		# glibc --list can exit 0 with unresolved symbol versions only on stderr.
		if _step == Step.LINK and result.get("err", "") != "":
			ok = false
		_on_result(ok, output)


func _on_owner(ok: bool, output: String) -> void:
	if not ok or output not in ["b false", "b true"]:
		_fail("Can't check WiVRn. Check busctl and the desktop session bus.")
		return
	_server_running = output == "b true"
	if _server_running:
		_starting_until = 0
	if _step == Step.RECHECK:
		if _server_running:
			_status(Step.STATUS)
		else:
			_start_dashboard()
		return
	_native = host.native_prefix()
	if _native.is_empty():
		_step = Step.FLATPAK
		host.query("flatpak", ["info", "--show-location", APP])
	else:
		_check_runtime(_native)


func _on_status(ok: bool, output: String) -> void:
	if ok:
		_starting_until = 0
	if not ok or not _ready_headset(output):
		_step = Step.WAIT
		_next_poll = host.ticks() + POLL_MS
		if ok and not _pairing:
			_pairing = true
			_deadline = host.ticks() + PAIRING_MS
			progress.emit("Open WiVRn on your headset and connect. Pair in the PC dashboard if needed.")
	elif _step != Step.CONFIRM:
		_check_sockets()
	elif _library_path() != _linked_library or not FileAccess.file_exists(_linked_library):
		_fail("WiVRn's OpenXR runtime changed. Retry to check the new installation.")
	else:
		cancel()
		connected.emit(_manifest)


func _on_result(ok: bool, output: String) -> void:
	match _step:
		Step.OWNER, Step.RECHECK:
			_on_owner(ok, output)
		Step.FLATPAK:
			if not ok or not output.begins_with("/") or output.contains("\n"):
				_fail("Install WiVRn on this PC and retry.")
			else:
				_check_runtime(output.path_join("files"))
		Step.LINK:
			if not ok or output.is_empty() or output.contains("=> not found"):
				_fail("Can't load WiVRn's OpenXR library on this PC. Check its dependencies.")
			elif _server_running:
				_status(Step.STATUS)
			else:
				_check_owner(Step.RECHECK)
		Step.STATUS, Step.CONFIRM:
			_on_status(ok, output)
		Step.SOCKETS:
			if ok and _sockets_ready(output):
				_status(Step.CONFIRM)
			else:
				_fail("Check the WiVRn and PipeWire sockets in this desktop session and retry.")
