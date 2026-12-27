extends Node

signal progress(message: String)
signal connected(manifest: String)
signal failed(message: String)

const APP := "io.github.wivrn.wivrn"
const BUS := "io.github.wivrn.Server"
const BUS_ARGS := ["--user", "--auto-start=no", "--timeout=2"]

enum Step { IDLE, OWNER, FLATPAK, LINK, STATUS, SOCKETS, CONFIRM }

var host := preload("res://xr/entry/wivrn_host.gd").new()
var _step := Step.IDLE
var _deadline := 0
var _manifest := ""


func _ready() -> void:
	set_process(false)


func begin() -> void:
	if _step != Step.IDLE:
		return
	_deadline = host.ticks() + 15000
	set_process(true)
	_step = Step.OWNER
	host.query("busctl", BUS_ARGS + ["call", "org.freedesktop.DBus", "/org/freedesktop/DBus",
		"org.freedesktop.DBus", "NameHasOwner", "s", BUS])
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


func _check_runtime(prefix: String) -> void:
	var directory := prefix.path_join("share/openxr/1")
	_manifest = directory.path_join("openxr_wivrn.x86_64.json")
	if not FileAccess.file_exists(_manifest):
		_manifest = directory.path_join("openxr_wivrn.json")
	var library := _library(prefix)
	if library.is_empty():
		_fail("WiVRn's OpenXR runtime is missing or invalid. Repair WiVRn and retry.")
		return
	# The Linux export is x86_64. Resolve dependencies with the host loader,
	# not ldd in the sandbox. --list does not start the runtime.
	_step = Step.LINK
	host.query("/lib64/ld-linux-x86-64.so.2", ["--list", library])


func _library(prefix: String) -> String:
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
	for lib: String in ["lib", "lib64", "lib/x86_64-linux-gnu"]:
		var installed := prefix.path_join(lib + "/wivrn/libopenxr_wivrn.so")
		if path.simplify_path() == installed and FileAccess.file_exists(installed):
			return installed
	return ""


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


func _process(_delta: float) -> void:
	if host.ticks() >= _deadline:
		_fail("WiVRn didn't respond. Check the dashboard and retry.")
		return
	var result := host.poll()
	if result.is_empty():
		return
	var ok: bool = result.code == 0
	var output: String = result.out
	match _step:
		Step.OWNER:
			if not ok or output not in ["b false", "b true"]:
				_fail("Can't check WiVRn. Check busctl and the desktop session bus.")
				return
			var native := host.native_prefix()
			if native.is_empty():
				_step = Step.FLATPAK
				host.query("flatpak", ["info", "--show-location", APP])
			else:
				_check_runtime(native)
		Step.FLATPAK:
			if not ok:
				_fail("Install WiVRn on this PC and retry.")
		Step.LINK:
			if not ok:
				_fail("Can't load WiVRn's OpenXR library on this PC. Check its dependencies.")
			else:
				_status(Step.STATUS)
		Step.STATUS, Step.CONFIRM:
			if not ok or not _ready_headset(output):
				_status(Step.STATUS)
			elif _step == Step.CONFIRM:
				cancel()
				connected.emit(_manifest)
			else:
				_step = Step.SOCKETS
				host.query("stat", ["-L", "--format=%f", "--", host.runtime_dir().path_join("wivrn/comp_ipc")])
		Step.SOCKETS:
			if ok and output.hex_to_int() & 0xf000 == 0xc000:
				_status(Step.CONFIRM)
			else:
				_fail("Can't reach the WiVRn runtime socket. Check the desktop session.")
