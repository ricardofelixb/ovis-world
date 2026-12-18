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
