extends "res://tests/case.gd"


func test_failure_reaches_the_shell() -> void:
	check(false, "Deliberate self-test failure")
