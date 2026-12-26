extends "res://tests/case.gd"


func test_delayed_failure_reaches_the_shell() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	await tree.process_frame
	await tree.process_frame
	check(false, "Deliberate delayed self-test failure")


func test_failure_reaches_the_shell() -> void:
	check(false, "Deliberate self-test failure")
