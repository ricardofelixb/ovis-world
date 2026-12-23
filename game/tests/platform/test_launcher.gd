extends "res://tests/case.gd"

const Launcher = preload("res://platform/companion_launcher.gd")


func test_package_and_restart_policy() -> void:
	check(Launcher.executable("Linux", "/opt/world") == "/opt/world/ovis-world-companion", "Linux")
	check(Launcher.executable("Windows", "C:/World") == "C:/World/ovis-world-companion.exe", "Windows")
	check(Launcher.executable("macOS", "Contents/MacOS") == "Contents/MacOS/ovis-world-companion", "macOS")
	var delays: Array[int] = []
	for attempt in 7:
		delays.append(Launcher.retry_ms(attempt))
	check(delays == [3000, 6000, 12000, 24000, 30000, 30000, 30000], "capped retry")


func test_a_line_that_waited_out_a_long_frame_still_counts() -> void:
	for line: String in ["OVIS_WORLD_IPC 1 9 %s\n" % "a".repeat(64), ""]:
		var file := FileAccess.create_temp(FileAccess.WRITE_READ)
		file.store_string(line)
		file.seek(0)
		var launcher := Launcher.new()
		launcher.link.state = Launcher.Link.State.STARTING
		launcher.pid = OS.get_process_id()
		launcher._pipes = {"stdio":file}
		launcher._deadline = Time.get_ticks_msec() - 1000
		launcher._process(0)
		check(launcher.link.state == (Launcher.Link.State.CONNECTING if line else Launcher.Link.State.RECONNECTING), "late line" if line else "no line")
		launcher.link.stop()
		launcher.free()
