extends "res://tests/case.gd"

const Host = preload("res://xr/entry/wivrn_host.gd")


func finish(host: Host) -> Dictionary:
	var deadline := Time.get_ticks_msec() + 3000
	while Time.get_ticks_msec() < deadline:
		var result := host.poll()
		if not result.is_empty():
			return result
		await (Engine.get_main_loop() as SceneTree).process_frame
	host.cancel()
	return {}


func test_linux_probe_reads_only_its_current_child_and_bounds_output() -> void:
	if OS.get_name() != "Linux":
		return
	var host := Host.new()
	host.query("sleep", ["30"])
	host.cancel()
	host.query("printf", ["%s\\n", "b true"])
	var result := await finish(host)
	check(result == { "code": 0, "out": "b true" }, "read a real nonblocking pipe after cancellation")
	host.query("false", [])
	result = await finish(host)
	check(result == { "code": 1, "out": "" }, "retain the exit status of the current child")
	host.query("stat", ["--", ProjectSettings.globalize_path("user://absent-file")])
	result = await finish(host)
	var diagnostics: String = result.get("err", "")
	check(diagnostics.contains("absent-file"), "retain stderr separately from stdout")
	host.query("printf", ["%0100000d", "1"])
	result = await finish(host)
	var exit_code: int = result.get("code", 0)
	check(exit_code != 0, "reject excess output rather than blocking or accepting truncation")
