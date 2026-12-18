extends "res://tests/case.gd"


func test_project_uses_the_expected_renderer() -> void:
	check(ProjectSettings.get_setting("rendering/renderer/rendering_method") == "forward_plus", "Expected Forward+")
