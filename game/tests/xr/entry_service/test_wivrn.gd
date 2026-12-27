extends "res://tests/case.gd"

const Service = preload("res://xr/entry/wivrn.gd")
const Host = preload("res://xr/entry/wivrn_host.gd")
const APP := "io.github.wivrn.wivrn"
const READY := 'b true\nb true\ns "applications"'
const MANIFEST := "share/openxr/1/openxr_wivrn.json"
const LIBRARY := "lib/wivrn/libopenxr_wivrn.so"


class FakeHost extends Host:
	var queries: Array[String] = []
	var replies: Array[Dictionary] = []
	var launches: Array[String] = []
	var launch_ok := true
	var simulate_dashboard := false
	var dashboard_pids: Array[int] = []
	var native := ""
	var now := 1000

	func native_prefix() -> String:
		return native

	func runtime_dir() -> String:
		return "/run/fake session"

	func ticks() -> int:
		return now

	func query(program: String, arguments: PackedStringArray) -> void:
		queries.append(program + " " + " ".join(arguments))

	func poll() -> Dictionary:
		var reply: Dictionary = {} if replies.is_empty() else replies.pop_front()
		return reply

	func launch(program: String, arguments: PackedStringArray) -> bool:
		launches.append(program + " " + " ".join(arguments))
		if simulate_dashboard:
			var started := super.launch("sleep", ["30"])
			if started and _dashboard not in dashboard_pids:
				dashboard_pids.append(_dashboard)
			return started
		return launch_ok

	func cancel() -> void:
		replies.clear()


var host := FakeHost.new()
var service := Service.new()
var errors: Array[String] = []
var manifests: Array[String] = []
var messages: Array[String] = []


func mount() -> void:
	service.host = host
	service.progress.connect(messages.append)
	service.failed.connect(errors.append)
	service.connected.connect(manifests.append)
	(Engine.get_main_loop() as SceneTree).root.add_child(service)


func install(root: String) -> String:
	var prefix := ProjectSettings.globalize_path("user://" + root)
	for file: String in [MANIFEST, LIBRARY, "bin/wivrn-dashboard", "bin/wivrn-server"]:
		var path := prefix.path_join(file)
		DirAccess.make_dir_recursive_absolute(path.get_base_dir())
		var handle := FileAccess.open(path, FileAccess.WRITE)
		if file == MANIFEST:
			handle.store_string(JSON.stringify({
				"file_format_version": "1.0.0",
				"runtime": { "name": "WiVRn", "library_path": "../../../" + LIBRARY },
			}))
		handle.close()
	return prefix


func reply(output: String, code := 0, diagnostics := "") -> void:
	host.replies.append({ "code": code, "out": output, "err": diagnostics })
	host.now += 600
	await (Engine.get_main_loop() as SceneTree).process_frame
	await (Engine.get_main_loop() as SceneTree).process_frame


func test_reuse_connected_native_server_after_runtime_and_handshake_checks() -> void:
	host.native = install("native")
	mount()
	service.begin()
	await reply("b true")
	check(host.queries[-1].ends_with("--list " + host.native.path_join(LIBRARY)), "check host linkage relative to manifest")
	await reply("linked")
	check(host.queries[-1].ends_with("get-property io.github.wivrn.Server /io/github/wivrn/Server io.github.wivrn.Server SessionRunning HeadsetConnected ClientTab"), "read only handshake properties")
	await reply(READY)
	check(host.queries[-1].ends_with("/run/fake session/wivrn/comp_ipc"), "check IPC in the caller's runtime directory")
	await reply("c1ed")
	check(manifests.is_empty(), "reconfirm the headset after checking the socket")
	await reply(READY)
	check(manifests == [host.native.path_join(MANIFEST)], "hand off the native runtime once")
	check(errors.is_empty() and host.launches.is_empty(), "never replace an external server")
	service.free()


func test_start_flatpak_dashboard_then_wait_for_pairing_and_a_live_client() -> void:
	var prefix := install("Flatpak Deployment/files")
	mount()
	service.begin()
	service.begin()
	await reply("b false")
	await reply(prefix.get_base_dir())
	check(host.queries[-1].ends_with("--list " + prefix.path_join(LIBRARY)), "use Flatpak's host library")
	await reply("linked")
	check(host.launches.is_empty(), "recheck ownership after discovery")
	await reply("b false")
	check(host.launches == ["flatpak run " + APP + " --no-manage-active-runtime"], "start the dashboard once without changing the global runtime")
	await reply("not exported yet", 1)
	await reply('b false\nb false\ns ""')
	check(" ".join(messages).to_lower().contains("pair"), "point the wearer to WiVRn for pairing")
	await reply('b true\nb false\ns "applications"')
	await reply('b false\nb true\ns "hidden"')
	await reply('b true\nb true\ns ""')
	check(host.queries[-1].contains("get-property") and manifests.is_empty(), "a session, stale tab or TCP accept alone is not a handshake")
	await reply(READY)
	check(host.queries[-1].ends_with("/run/fake session/wivrn/comp_ipc /run/fake session/pipewire-0"), "check both sockets shared with the sandbox")
	await reply("c1ed\nc1b6")
	await reply('b true\nb false\ns ""')
	check(manifests.is_empty(), "lost the headset before handoff")
	await reply(READY)
	await reply("c1ed\nc1b6")
	await reply('b true\nb true\ns "hidden"')
	check(manifests == [prefix.path_join(MANIFEST)] and errors.is_empty(), "return the deployment manifest, not /app or a global symlink")
	check(host.launches.size() == 1, "never restart on a failed handshake")
	service.free()


func test_native_launch_failure_then_retry_without_racing_an_external_server() -> void:
	host.native = install("native")
	host.launch_ok = false
	mount()
	service.begin()
	await reply("b false")
	await reply("linked")
	await reply("b false")
	check(host.launches == [host.native.path_join("bin/wivrn-dashboard --no-manage-active-runtime")], "use only the native dashboard")
	check(errors.size() == 1 and manifests.is_empty(), "report failed spawn")
	service.begin()
	await reply("b false")
	await reply("linked")
	await reply("b true")
	await reply(READY)
	await reply("c1ed")
	await reply(READY)
	check(manifests.size() == 1 and host.launches.size() == 1, "reuse a server started during discovery")
	service.free()


func request_stopped_server() -> void:
	service.begin()
	await reply("b false")
	await reply("linked")
	await reply("b false")


func test_retry_after_server_failure_with_surviving_dashboard() -> void:
	if OS.get_name() != "Linux":
		service.free()
		return
	host.native = install("native")
	host.simulate_dashboard = true
	mount()
	await request_stopped_server()
	service.cancel()
	await request_stopped_server()
	check(host.dashboard_pids.size() == 1, "reuse a launch still in progress")
	host.now += 16000
	await reply("", 1)
	check(errors.size() == 1, "time out a server that never acquired the bus name")
	await request_stopped_server()
	check(host.dashboard_pids.size() == 2, "retry startup even when the old dashboard is alive")
	for pid in host.dashboard_pids:
		if OS.is_process_running(pid):
			OS.kill(pid)
	service.free()


func test_bound_startup_and_pairing_but_never_time_out_play() -> void:
	host.native = install("native")
	mount()
	service.begin()
	await reply("b false")
	await reply("linked")
	await reply("b false")
	await reply("", 1)
	host.now += 16000
	await reply(READY)
	check(errors.size() == 1 and manifests.is_empty(), "bound startup even with no response")
	service.begin()
	await reply("b true")
	await reply("linked")
	await reply('b false\nb false\ns ""')
	host.now += 121000
	await reply(READY)
	check(errors.size() == 2 and errors[-1].contains("headset"), "disconnected timeout tells the wearer what to do")
	service.begin()
	await reply("b true")
	await reply("linked")
	await reply(READY)
	await reply("c1ed")
	await reply(READY)
	host.now += 600000
	await reply(READY)
	check(errors.size() == 2 and manifests.size() == 1 and not service.is_processing(), "no polling after handoff")
	service.free()


func test_cancel_and_exit_discard_pending_confirmation_before_retry() -> void:
	host.native = install("native")
	mount()
	service.begin()
	await reply("b true")
	await reply("linked")
	await reply(READY)
	await reply("c1ed")
	host.replies.append({ "code": 0, "out": READY })
	service.cancel()
	service.cancel()
	service.begin()
	await reply("b true")
	await reply("linked")
	check(errors.is_empty() and manifests.is_empty() and host.queries[-1].contains("get-property"), "ignore canceled completion on reentry")
	host.replies.append({ "code": 0, "out": READY })
	service.free()
	check(host.replies.is_empty() and errors.is_empty() and manifests.is_empty(), "tree exit cancels pending probe silently")


func test_unusable_host_runtime_and_missing_pipewire_block_flatpak_handoff() -> void:
	var prefix := install("deployment/files")
	mount()
	service.begin()
	await reply("b true")
	await reply(prefix.get_base_dir())
	await reply("libvulkan.so.1 => not found")
	check(errors.size() == 1 and errors[0].contains("dependencies"), "loader output can report unresolved dependencies")
	service.begin()
	await reply("b true")
	await reply(prefix.get_base_dir())
	await reply("linked")
	await reply(READY)
	await reply("c1ed\n81a4")
	check(errors.size() == 2 and errors[-1].contains("PipeWire"), "an ordinary file is not a socket")
	DirAccess.remove_absolute(prefix.path_join(LIBRARY))
	service.begin()
	await reply("b false")
	await reply(prefix.get_base_dir())
	check(errors.size() == 3 and host.launches.is_empty() and manifests.is_empty(), "reject a dangling runtime before launching")
	service.free()


func test_reject_stderr_only_loader_version_failure_with_success_exit() -> void:
	var prefix := install("incompatible/files")
	mount()
	service.begin()
	await reply("b false")
	await reply(prefix.get_base_dir())
	await reply("libc.so.6 => /lib/libc.so.6", 0, "libc.so.6: version 'GLIBC_9.34' not found")
	check(errors.size() == 1 and errors[0].contains("dependencies"), "reject unresolved symbol versions")
	check(host.launches.is_empty() and not service.is_processing(), "stop before launch without exposing diagnostics")
	service.free()


func test_do_not_hand_off_a_runtime_removed_while_pairing() -> void:
	host.native = install("removed")
	mount()
	service.begin()
	await reply("b true")
	await reply("linked")
	await reply('b false\nb false\ns ""')
	await reply(READY)
	await reply("c1ed")
	DirAccess.remove_absolute(host.native.path_join(LIBRARY))
	await reply(READY)
	check(errors.size() == 1 and manifests.is_empty(), "don't pass a stale manifest to XR")
	service.free()


func test_unavailable_bus_is_not_a_stopped_server() -> void:
	mount()
	service.begin()
	await reply("untrusted probe text", 1)
	check(errors.size() == 1 and not errors[0].contains("untrusted"), "no external command output in status")
	check(host.queries.size() == 1 and host.launches.is_empty(), "do not start a competing server")
	service.free()


func test_missing_installation_is_only_checked_on_request() -> void:
	mount()
	await (Engine.get_main_loop() as SceneTree).process_frame
	check(host.queries.is_empty() and host.launches.is_empty(), "desktop startup is inert")
	host.replies.assign([{ "code": 0, "out": "b false" }, { "code": 1, "out": "" }])
	service.begin()
	for frame in 6:
		await (Engine.get_main_loop() as SceneTree).process_frame
	check(host.queries.size() == 2 and host.queries[0].contains("NameHasOwner s io.github.wivrn.Server"), "check for an owner before launch")
	check(not host.queries.is_empty() and host.queries[-1] == "flatpak info --show-location " + APP, "discover the installed deployment")
	check(errors.size() == 1 and errors[0].contains("Install WiVRn"), "offer installation and allow retry")
	check(manifests.is_empty() and host.launches.is_empty(), "no blind launch")
	service.free()
