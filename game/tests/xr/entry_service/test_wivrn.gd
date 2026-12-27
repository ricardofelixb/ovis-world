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
		return true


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


func reply(output: String, code := 0) -> void:
	host.replies.append({ "code": code, "out": output })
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
