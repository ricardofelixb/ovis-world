extends TextEdit

## Let TextEdit shape the actual file so selection, wrapping, IME and undo keep
## their native offsets. Decorate just the visible lines at the same positions.
const Markdown = preload("res://core/files/markdown_renderer.gd")
const GREEN := Color("16534a")
const RUST := Color("96502a")
const MARK := Color("987750")


class Ink extends SyntaxHighlighter:
	static var _strong := RegEx.create_from_string("(\\*\\*|__)([^\\n]+?)\\1")


	# Entry n is the open fence immediately before line n. Reuse the
	# unchanged prefix when a keystroke changes later lines.
	var fences := PackedStringArray([""])


	func invalidate(first: int, last: int) -> void:
		fences.resize(mini(fences.size(), maxi(0, mini(first, last)) + 1))
		clear_highlighting_cache()


	func literal(line: int) -> bool:
		var field := get_text_edit()
		while fences.size() <= line + 1:
			var source := field.get_line(fences.size() - 1)
			var fence := fences[-1]
			if Markdown._indent(source) < 4:
				var stripped := source.strip_edges()
				if fence.is_empty():
					var found := Markdown._fence.search(stripped)
					if found:
						fence = found.get_string()
				elif stripped.begins_with(fence) and stripped.count(fence[0]) == stripped.length():
					fence = ""
			fences.append(fence)
		return not fences[line].is_empty() or not fences[line + 1].is_empty() or Markdown._indent(field.get_line(line)) >= 4


	static func task_column(source: String) -> int:
		var plain := source.strip_edges(true, false)
		var item := Markdown._item.search(plain)
		if "\t" in source or source.length() > 4096 or not item or not Markdown._task.search(plain.substr(item.get_end())):
			return -1
		return source.length() - plain.length() + item.get_end()


	func _get_line_syntax_highlighting(line: int) -> Dictionary:
		var field := get_text_edit()
		var source := field.get_line(line)
		var colors := {}
		if source.length() > 4096 or "\t" in source or literal(line):
			return colors
		var marker := MARK if field.has_focus() and line == field.get_caret_line() else Color.TRANSPARENT
		var heading := Markdown._heading.search(source)
		if heading:
			colors[0] = {"color":marker}
			colors[heading.get_start(2)] = {"color":GREEN}
		var task := Ink.task_column(source)
		var item := Markdown._item.search(source.strip_edges(true, false))
		if item:
			var at := source.length() - source.strip_edges(true, false).length()
			colors[at] = {"color":Color.TRANSPARENT if task >= 0 or item.get_string(2).is_empty() else RUST}
			colors[task + 3 if task >= 0 else at + item.get_end()] = {"color":field.get_theme_color("font_color")}
		for found in Ink._strong.search_all(source):
			colors[found.get_start()] = {"color":marker}
			colors[found.get_start(2)] = {"color":GREEN}
			colors[found.get_end(2)] = {"color":marker}
			colors[found.get_end()] = {"color":GREEN if heading else field.get_theme_color("font_color")}
		colors.sort()
		return colors


var _ink := Ink.new()


func _init() -> void:
	wrap_mode = LINE_WRAPPING_BOUNDARY
	syntax_highlighter = _ink
	lines_edited_from.connect(_ink.invalidate)
	caret_changed.connect(_refresh)
	focus_entered.connect(_refresh)
	focus_exited.connect(_refresh)


func _refresh() -> void:
	syntax_highlighter.clear_highlighting_cache()
	queue_redraw()


func on_task() -> bool:
	var line := get_caret_line()
	return Ink.task_column(get_line(line)) >= 0 and not _ink.literal(line)


func toggle_task(line: int) -> void:
	var source := get_line(line)
	var at := Ink.task_column(source)
	if editable and at >= 0 and not _ink.literal(line):
		source[at + 1] = "x" if source[at + 1] == " " else " "
		set_line(line, source)


func _box(line: int, column: int) -> Rect2:
	var start := get_rect_at_line_column(line, column)
	return Rect2(start.position.x, start.position.y + (get_line_height() - 16) / 2.0, 16, 16)


func _gui_input(event: InputEvent) -> void:
	var click := event as InputEventMouseButton
	if click and click.pressed and click.button_index == MOUSE_BUTTON_LEFT:
		var line := get_line_column_at_pos(Vector2i(click.position)).y
		if line >= 0 and not _ink.literal(line):
			var at := Ink.task_column(get_line(line))
			if at >= 0 and _box(line, at).grow(3).has_point(click.position):
				toggle_task(line)
				accept_event()


func _draw() -> void:
	if not editable or not is_visible_in_tree():
		return
	var last := mini(get_line_count(), get_last_full_visible_line() + 2)
	for line in range(get_first_visible_line(), last):
		var source := get_line(line)
		if source.length() > 4096 or "\t" in source or _ink.literal(line):
			continue
		var task := Ink.task_column(source)
		if task >= 0:
			var box := _box(line, task)
			var done := source[task + 1] != " "
			draw_rect(box, GREEN, done, -1.0 if done else 1.5)
			if done:
				var p := box.position
				draw_polyline(PackedVector2Array([p + Vector2(3, 8), p + Vector2(7, 12), p + Vector2(14, 4)]), Color.WHITE, 2, true)
		else:
			var plain := source.strip_edges(true, false)
			var item := Markdown._item.search(plain)
			if item and item.get_string(2).is_empty():
				var box := _box(line, source.length() - plain.length())
				draw_circle(box.position + Vector2(3, 8), 3, RUST, true, -1, true)
		var heading := Markdown._heading.search(source)
		if heading and not Ink._strong.search(source):
			_weight(line, source, heading.get_start(2), source.length())
		else:
			for found in Ink._strong.search_all(source):
				_weight(line, source, found.get_start(2), found.get_end(2))


# A second impression adds weight without shifting the caret or reflowing the paragraph.
func _weight(line: int, source: String, start: int, end: int) -> void:
	var font := get_theme_font("font")
	var points := get_theme_font_size("font_size")
	var offset := 0
	for row in get_line_wrapped_text(line):
		var first := maxi(offset, start)
		offset += row.length()
		if first >= mini(offset, end):
			continue
		var rect := get_rect_at_line_column(line, first + 1)
		if rect.position.x < 0:
			continue
		var baseline := Vector2(rect.position) + Vector2(0.9, roundf((get_line_height() - font.get_height(points)) / 2 + font.get_ascent(points)))
		draw_string(font, baseline, source.substr(first, mini(offset, end) - first), HORIZONTAL_ALIGNMENT_LEFT, -1, points, GREEN)
