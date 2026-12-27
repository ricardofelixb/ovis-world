extends "res://tests/case.gd"

const Transfer = preload("res://xr/entry/transfer.gd")
const MANIFEST := "/runtime with spaces/WiVRn.json"

class Processes extends Transfer.Processes:
	var program := ""
	var arguments := PackedStringArray()
	var runtime := ""
	var alive := true
	var companion := true
	var stops := 0
	var killed := false

	func spawn(path: String, args: PackedStringArray) -> int:
		program = path
		arguments = args
		runtime = OS.get_environment("XR_RUNTIME_JSON")
		return 42 if alive else -1

	func running(pid: int) -> bool:
		return companion if pid == 17 else alive

	func stop_host() -> int:
		stops += 1
		return 17

	func kill(pid: int) -> void:
		if pid == 17:
			companion = false
		else:
			killed = pid == 42
			alive = false

	func user_args() -> PackedStringArray:
		return arguments.slice(arguments.find("--") + 1)


func test_timeout_during_retirement_cannot_overlap_a_restarted_host() -> void:
	var processes := Processes.new()
	var sender := Transfer.new(processes)
	var receiver := Transfer.new(processes)
	check(sender.launch(MANIFEST) and receiver.receive(processes.user_args()), "establish handoff")
	receiver.ready()
	check(sender.poll(processes.stop_host) == Transfer.Result.WAIT and processes.companion, "allow time for bye")
	check(sender.poll(processes.stop_host, Time.get_ticks_msec() + Transfer.TIMEOUT_MS) == Transfer.Result.FAILED, "deadline")
	check(processes.killed and not processes.companion, "reap stuck children before restoring desktop")
	check(receiver.poll(processes.stop_host) == Transfer.Result.QUIT, "no late takeover")


func test_source_and_package_wait_for_the_new_view_then_retire_one_host() -> void:
	var runtime := OS.get_environment("XR_RUNTIME_JSON")
	var had_runtime := OS.has_environment("XR_RUNTIME_JSON")
	for editor: bool in [true, false]:
		var processes := Processes.new()
		var sender := Transfer.new(processes)
		var receiver := Transfer.new(processes)
		check(sender.launch(MANIFEST, editor), "start candidate")
		var args := PackedStringArray(["--xr-mode", "on", "--rendering-method", "mobile", "--", "--vr-path", "vr-arrival", "--handoff", processes.arguments[-1]])
		if editor:
			args = PackedStringArray(["--path", ProjectSettings.globalize_path("res://")]) + args
		check(processes.program == OS.get_executable_path() and processes.arguments == args, "only the current engine, project and fixed route")
		check(processes.runtime == MANIFEST and OS.has_environment("XR_RUNTIME_JSON") == had_runtime and OS.get_environment("XR_RUNTIME_JSON") == runtime, "runtime scoped to child")
		check(receiver.receive(processes.user_args()), "valid launch ticket")
		check(sender.poll(processes.stop_host) == Transfer.Result.WAIT and processes.stops == 0, "desktop still owns the host")
		receiver.ready()
		check(sender.poll(processes.stop_host) == Transfer.Result.WAIT and processes.stops == 1, "stop old host before authorizing the new one")
		check(receiver.poll(processes.stop_host) == Transfer.Result.WAIT, "no overlap")
		processes.companion = false
		check(sender.poll(processes.stop_host) == Transfer.Result.QUIT and processes.stops == 1, "desktop retires")
		check(receiver.poll(processes.stop_host) == Transfer.Result.START, "start live host exactly once")
		check(not Transfer.new(processes).receive(processes.user_args()), "consumed ticket cannot relaunch")
