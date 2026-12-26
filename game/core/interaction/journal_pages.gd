extends Control

const Ui = preload("res://core/ui/theme.gd")
const INK := Color("273a32")
const GREEN := Color("21554d")
const RUSSET := Color("87492c")
const MUTED := Color("776145")
var list := ItemList.new()
var general := Button.new()
var all := Button.new()
var project := Button.new()
var search := LineEdit.new()
var folder := Label.new()
var title := LineEdit.new()
var editor := preload("journal_editor.gd").new()
var message := Label.new()
var save := Button.new()
var discard := Button.new()
var create := Button.new()
var close := Button.new()
var _contents: VBoxContainer
var _hint := Label.new()
var _write := Label.new()
var _fade: Tween
var reduced_motion := false
var current := -1
var _count := Label.new()
var _serif := SystemFont.new()
var _sheet := ColorRect.new()
var _turn := ColorRect.new()
var _flip: Tween


func _init() -> void:
	_serif.font_names = PackedStringArray(["Georgia", "Liberation Serif", "DejaVu Serif", "Times New Roman"])
	_sheet.material = ShaderMaterial.new()
	(_sheet.material as ShaderMaterial).shader = preload("journal_paper.gdshader")
	add_child(_sheet)
	_sheet.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	_contents = _column(0)
	_index(_contents)
	_leaf(_column(1))
	for field: Control in [editor, title, search, list]:
		field.focus_entered.connect(_focus)
		field.focus_exited.connect(_focus)
	editor.caret_changed.connect(_writing_hint)
	_turn.mouse_filter = MOUSE_FILTER_IGNORE
	add_child(_turn)
	_turn.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	_turn.material = ShaderMaterial.new()
	(_turn.material as ShaderMaterial).shader = preload("journal_turn.gdshader")
	_turn.hide()


func _ready() -> void:
	get_viewport().size_changed.connect(fit)
	fit()


func fit() -> void:
	var screen := get_viewport_rect().size
	var factor := minf(screen.x / 1024.0, screen.y / 680.0)
	scale = Vector2.ONE * factor
	size = Vector2(minf(screen.x / factor * 0.92, 966), minf(screen.y / factor * 0.92, 760)).round()
	position = ((screen - size * factor) / 2).round()
	(_sheet.material as ShaderMaterial).set_shader_parameter("dimensions", size)


func bind_cover(dye: Color) -> void:
	(_sheet.material as ShaderMaterial).set_shader_parameter("binding", dye)


func _column(side: int) -> VBoxContainer:
	var column := VBoxContainer.new()
	add_child(column)
	column.set_anchor_and_offset(SIDE_RIGHT, (side + 1) * 0.5, -48)
	column.set_anchor_and_offset(SIDE_LEFT, side * 0.5, 48)
	column.set_anchor_and_offset(SIDE_TOP, 0, 42)
	column.set_anchor_and_offset(SIDE_BOTTOM, 1, -39)
	column.add_theme_constant_override("separation", 14)
	return column


func _row(column: Control) -> HBoxContainer:
	var row := HBoxContainer.new()
	column.add_child(row)
	row.add_theme_constant_override("separation", 6)
	return row


func _label(parent: Control, label: Label, words: String, points: int, color: Color) -> void:
	parent.add_child(label)
	label.text = words
	label.add_theme_font_size_override("font_size", points)
	label.add_theme_color_override("font_color", color)


func _button(row: Control, button: Button, words: String) -> void:
	row.add_child(button)
	button.text = words
	button.add_theme_font_size_override("font_size", 14)
	for state: String in ["normal", "hover", "pressed", "disabled", "hover_pressed", "focus"]:
		var box := Ui.box(Color.TRANSPARENT, Ui.RIM, 5, 0)
		if state == "focus" or state == "hover":
			box.border_width_bottom = 1
		button.add_theme_stylebox_override(state, box)
		var color := "font_color" if state == "normal" else "font_" + state + "_color"
		button.add_theme_color_override(color, GREEN if "pressed" in state or state == "focus" else RUSSET if state == "hover" else MUTED)


func _bookmark(tab: Button) -> void:
	var ink := GREEN if tab.button_pressed else Color("b39871")
	tab.draw_colored_polygon(PackedVector2Array([Vector2(3, 5), Vector2(13, 5),
		Vector2(13, 22), Vector2(8, 18), Vector2(3, 22)]), ink)


func _focus() -> void:
	var writing := editor.has_focus() or title.has_focus()
	_hint.text = "Enter   Open" if search.has_focus() else "J K   Browse     ← →   Section"
	_write.visible = list.has_focus() and editor.editable and not discard.visible
	close.text = "Esc   Index" if writing or search.has_focus() else "Esc   Close"
	_writing_hint()
	var opacity := 0.76 if writing else 1.0
	if _fade:
		_fade.kill()
	if reduced_motion:
		_contents.modulate.a = opacity
	else:
		_fade = create_tween()
		_fade.tween_property(_contents, "modulate:a", opacity, 0.16)


func _writing_hint() -> void:
	if editor.has_focus() and editor.editable and editor.on_task():
		_hint.text = "Ctrl Enter   Check task"
	elif editor.has_focus() or title.has_focus():
		_hint.text = "Ctrl S   Save"


func _field(parent: Control, field: LineEdit, hint: String, points: int) -> void:
	parent.add_child(field)
	field.placeholder_text = hint
	field.add_theme_font_size_override("font_size", points)
	field.add_theme_color_override("font_color", INK)
	field.add_theme_color_override("font_uneditable_color", INK)
	field.add_theme_color_override("font_placeholder_color", MUTED)
	field.add_theme_color_override("caret_color", GREEN)
	field.add_theme_color_override("selection_color", Color("31625455"))
	for state: String in ["normal", "focus", "read_only"]:
		var box := Ui.box(Color.TRANSPARENT, GREEN if state == "focus" else Color("b39871"), 6, 0)
		box.border_width_bottom = 1
		field.add_theme_stylebox_override(state, box)


func _index(column: VBoxContainer) -> void:
	var top := _row(column)
	var heading := Label.new()
	_label(top, heading, "Index", 34, INK)
	heading.add_theme_font_override("font", _serif)
	top.add_spacer(false)
	_label(top, _count, "", 15, MUTED)
	var tabs := _row(column)
	_button(tabs, all, "All notes")
	tabs.add_spacer(false)
	_button(tabs, project, "")
	tabs.add_spacer(false)
	_button(tabs, general, "General")
	for tab: Button in [all, project, general]:
		tab.toggle_mode = true
		tab.alignment = HORIZONTAL_ALIGNMENT_LEFT
		tab.draw.connect(_bookmark.bind(tab))
		for state: String in ["normal", "hover", "pressed", "disabled", "hover_pressed", "focus"]:
			tab.get_theme_stylebox(state).content_margin_left = 20
	project.clip_text = true
	project.custom_minimum_size.x = 126
	_field(column, search, "/    Search notes", 15)
	search.clear_button_enabled = true
	column.add_child(list)
	list.size_flags_vertical = SIZE_EXPAND_FILL
	list.allow_search = false
	list.allow_reselect = true
	list.add_theme_color_override("guide_color", Color.TRANSPARENT)
	list.add_theme_font_override("font", _serif)
	list.add_theme_font_size_override("font_size", 21)
	list.add_theme_constant_override("v_separation", 14)
	list.add_theme_color_override("font_color", INK)
	list.add_theme_color_override("font_selected_color", GREEN)
	list.add_theme_color_override("font_hovered_color", RUSSET)
	list.add_theme_color_override("font_hovered_selected_color", GREEN)
	for state: String in ["panel", "focus", "selected", "selected_focus", "hovered", "hovered_selected", "hovered_selected_focus"]:
		var box := Ui.box(Color("8b5c2315") if state == "hovered" else Color.TRANSPARENT, GREEN, 6, 0)
		if "selected" in state:
			box.bg_color = Color("ba904416")
			box.border_color = Color("b07a32")
			box.border_width_left = 3
			box.expand_margin_left = 6
		list.add_theme_stylebox_override(state, box)
	var foot := _row(column)
	_label(foot, _hint, "", 14, MUTED)
	foot.add_spacer(false)
	_button(foot, create, "Ctrl N   New")


func _leaf(column: VBoxContainer) -> void:
	var top := _row(column)
	_label(top, folder, "", 14, RUSSET)
	folder.uppercase = true
	folder.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	folder.size_flags_horizontal = SIZE_EXPAND_FILL
	_button(top, close, "Esc   Close")
	close.focus_mode = FOCUS_NONE
	_field(column, title, "Untitled", 32)
	title.add_theme_font_override("font", _serif)
	title.add_theme_stylebox_override("read_only", Ui.box(Color.TRANSPARENT, Color.TRANSPARENT, 6))
	column.add_child(editor)
	editor.draw.connect(_frontispiece)
	editor.size_flags_vertical = SIZE_EXPAND_FILL
	editor.add_theme_font_override("font", _serif)
	editor.add_theme_font_size_override("font_size", 20)
	editor.add_theme_constant_override("line_spacing", 10)
	editor.add_theme_color_override("font_color", INK)
	editor.add_theme_color_override("font_placeholder_color", MUTED)
	editor.add_theme_color_override("caret_color", GREEN)
	editor.add_theme_color_override("selection_color", Color("31625444"))
	for state: String in ["normal", "read_only", "focus"]:
		editor.add_theme_stylebox_override(state, Ui.box(Color.TRANSPARENT, Color.TRANSPARENT, 6))
	var foot := _row(column)
	_label(foot, message, "", 14, RUSSET)
	message.size_flags_horizontal = SIZE_EXPAND_FILL
	message.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_label(foot, _write, "Enter   Write", 14, GREEN)
	_button(foot, discard, "Discard")
	_button(foot, save, "Save")
	discard.tooltip_text = "Ctrl+Shift+D"
	save.tooltip_text = "Ctrl+S"
	recovery(false)


func recovery(show_actions: bool) -> void:
	discard.visible = show_actions
	save.visible = show_actions
	discard.text = "Discard"
	_write.visible = list.has_focus() and editor.editable and not show_actions


func index() -> int:
	return list.get_selected_items()[0] if list.is_anything_selected() else -1


func number() -> void:
	current = index()
	_count.text = "%02d   /   %02d" % [current + 1, list.item_count] if current >= 0 else "1 note" if list.item_count == 1 else "%d notes" % list.item_count


func turn(direction: int) -> void:
	if _flip:
		_flip.kill()
	_turn.show()
	var ink := _turn.material as ShaderMaterial
	ink.set_shader_parameter("direction", direction)
	ink.set_shader_parameter("progress", 0.0)
	_flip = create_tween()
	_flip.tween_property(ink, "shader_parameter/progress", 1.0, 0.23).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	_flip.tween_callback(_turn.hide)


# Repeat the gilt sunrise stamped into the cover on the flyleaf.
func _frontispiece() -> void:
	if editor.editable or title.visible:
		return
	var center := editor.size * 0.5 - Vector2(0, 30)
	var gold := Color("af8046")
	for i in 17:
		var ray := Vector2.RIGHT.rotated(-PI * i / 16)
		editor.draw_line(center + ray * 36, center + ray * (51 if i % 2 == 0 else 44), gold, 2, true)
	for i in 5:
		var half := Vector2(34 - 5 * i, 0)
		var water := center + Vector2(0, i * 5)
		editor.draw_line(water - half, water + half, gold, 2, true)
	editor.draw_string(_serif, Vector2(0, center.y + 68), "Choose a note or start a new one.", HORIZONTAL_ALIGNMENT_CENTER, editor.size.x, 20, MUTED)
