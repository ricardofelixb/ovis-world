extends "res://tests/case.gd"

const Service = preload("res://xr/entry/wivrn.gd")
const Host = preload("res://xr/entry/wivrn_host.gd")
const APP := "io.github.wivrn.wivrn"


class FakeHost extends Host:
	var queries: Array[String] = []
	var replies: Array[Dictionary] = []
	var launches: Array[String] = []

	func native_prefix() -> String:
		return ""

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
