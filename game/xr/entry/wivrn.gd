extends Node

signal progress(message: String)
signal connected(manifest: String)
signal failed(message: String)

const APP := "io.github.wivrn.wivrn"
const BUS := "io.github.wivrn.Server"
const BUS_ARGS := ["--user", "--auto-start=no", "--timeout=2"]

enum Step { IDLE, OWNER, FLATPAK }

var host := preload("res://xr/entry/wivrn_host.gd").new()
var _step := Step.IDLE
var _deadline := 0


func _ready() -> void:
	set_process(false)


func begin() -> void:
	if _step != Step.IDLE:
		return
	_deadline = Time.get_ticks_msec() + 15000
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


func _process(_delta: float) -> void:
	if Time.get_ticks_msec() >= _deadline:
		_fail("WiVRn didn't respond. Check the dashboard and retry.")
		return
	var result := host.poll()
	if result.is_empty():
		return
	match _step:
		Step.OWNER:
			if result.code != 0 or result.out not in ["b false", "b true"]:
				_fail("Can't check WiVRn. Check busctl and the desktop session bus.")
			elif host.native_prefix().is_empty():
				_step = Step.FLATPAK
				host.query("flatpak", ["info", "--show-location", APP])
		Step.FLATPAK:
			if result.code != 0:
				_fail("Install WiVRn on this PC and retry.")
