extends SceneTree

const TestCase = preload("res://tests/case.gd")

var tests: int = 0
var failures: int = 0
var parse_error: bool = false


func _initialize() -> void:
	# Scene tests need autoloads and the root viewport inside the tree.
	_run.call_deferred()


func _run() -> void:
	await run_directory(OS.get_cmdline_user_args()[0])
	print("%d tests, %d failures" % [tests, failures])
	if tests == 0:
		printerr("No tests found")
	quit(2 if parse_error else int(failures > 0 or tests == 0))


func run_directory(path: String) -> void:
	for file: String in DirAccess.get_files_at(path):
		if file.match("test_*.gd"):
			await run_script(path.path_join(file))
	for child: String in DirAccess.get_directories_at(path):
		await run_directory(path.path_join(child))


func run_script(path: String) -> void:
	var script: GDScript = load(path) as GDScript
	if not script or not script.can_instantiate():
		parse_error = true
		return
	for method: Dictionary in script.get_script_method_list():
		var name: String = str(method.name)
		if name.begins_with("test_"):
			print(path, ":", name)
			tests += 1
			var instance: Object = script.new()
			await instance.call(name)
			if instance is TestCase:
				failures += (instance as TestCase).failures
