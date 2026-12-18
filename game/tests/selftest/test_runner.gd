extends "res://tests/case.gd"


func test_project_uses_the_expected_renderer() -> void:
	var renderer: String = ProjectSettings.get_setting("rendering/renderer/rendering_method")
	check(renderer == "forward_plus", "Expected Forward+")
