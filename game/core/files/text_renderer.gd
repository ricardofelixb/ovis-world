extends Control

## Shows text files in the file viewer, read only, with line numbers and code colors.
## Only the start of a large file: the code editor behind it gets slow and heavy well before 4 MiB.

const View = preload("res://core/terminal/terminal_view.gd")
const UiTheme = preload("res://core/ui/theme.gd")
const FONT := preload(View.FONT_PATH)
const MAX_BYTES := 1024 * 1024
const MAX_LINES := 20_000
const MAX_LINE := 10_000 # Characters.
## By extension: what starts a comment, what surrounds a string, and the keywords.
const LANGUAGES := {
	"gd": [["#"], ['"""', "'''", '"', "'"], "and as assert await break breakpoint class class_name const continue elif else enum extends false for func if in is match not null or pass return self signal static super true var void when while yield"],
	"ts": [["//", "/*"], ['"', "'", "`"], "abstract any as async await boolean break case catch class const continue debugger declare default delete do else enum export extends false finally for from function get if implements import in instanceof interface keyof let namespace never new null number of private protected public readonly return satisfies set static string super switch this throw true try type typeof undefined unknown var void while with yield"],
	"sh": [["#"], ['"', "'"], "break case continue declare do done elif else esac exit export fi for function if in local readonly return select set shift source then time trap unset until while"],
	# No single quote: it also starts a lifetime.
	"rs": [["//", "/*"], ['"'], "as async await break const continue crate dyn else enum extern false fn for if impl in let loop match mod move mut pub ref return self Self static struct super trait true type unsafe use where while"],
	"py": [["#"], ['"""', "'''", '"', "'"], "False None True and as assert async await break case class continue def del elif else except finally for from global if import in is lambda match nonlocal not or pass raise return try while with yield"],
	"json": [[], ['"'], "false null true"],
	# No single quote: an apostrophe in plain text would color every line after it.
	"yaml": [["#"], ['"'], "false no null off on true yes"],
	"toml": [["#"], ['"""', "'''", '"', "'"], "false true"],
}
const ALIASES := {"tsx":"ts", "js":"ts", "jsx":"ts", "yml":"yaml"}

# Tests swap this so they never touch the host clipboard.
var clipboard_set := func(text: String) -> void: DisplayServer.clipboard_set(text)
var _edit := CodeEdit.new()
var _line := -1


static func takes(info: Dictionary) -> bool:
	return info.kind == "text"


static func label() -> String:
	return "Text"


static func shows_lines() -> bool:
	return true


## Runs on a worker thread. `content` is the text to show, with `\n` line ends.
## A view that is slower to draw passes lower limits: whole KiB, and whole thousands of lines.
static func decode(bytes: PackedByteArray, max_bytes := MAX_BYTES, max_lines := MAX_LINES) -> Dictionary:
	if bytes.has(0):
		return {"error":"unsupported"}
	var cut := bytes.size() > max_bytes
	if cut:
		var end := max_bytes
		while end > max_bytes - 3 and bytes[end] & 0xc0 == 0x80: # Not in the middle of a character.
			end -= 1
		bytes = bytes.slice(0, end)
	var lines := _utf8(bytes).replace("\r\n", "\n").trim_suffix("\n").split("\n", true, max_lines)
	var notes: Array[String] = []
	if lines.size() > max_lines:
		lines.resize(max_lines)
		notes.append("Showing the first %d,000 lines" % (max_lines / 1000))
	elif cut:
		var kib := max_bytes / 1024
		notes.append("Showing the first " + ("%d MiB" % (kib / 1024) if kib % 1024 == 0 else "%d KiB" % kib))
	var long := false
	for i in lines.size():
		if lines[i].length() > MAX_LINE:
			lines[i] = lines[i].left(MAX_LINE)
			long = true
	if long:
		notes.append("Lines are cut at 10,000 characters")
	var result := {"content":"\n".join(lines)}
	if notes:
		result.note = "   ·   ".join(notes)
	return result


# Godot logs every byte that is not UTF-8, so those are replaced before it sees them.
static func _utf8(bytes: PackedByteArray) -> String:
	var clean := PackedByteArray()
	var from := 0
	var at := 0
	var size := bytes.size()
	while at < size:
		var lead := bytes[at]
		if lead < 0x80:
			at += 1
			continue
		var length := 0
		if lead >= 0xc2 and lead <= 0xf4:
			length = 2 if lead < 0xe0 else 3 if lead < 0xf0 else 4
		# The second byte's range rules out overlong forms, surrogates and what Unicode doesn't reach.
		var low := 0xa0 if lead == 0xe0 else 0x90 if lead == 0xf0 else 0x80
		var high := 0x9f if lead == 0xed else 0x8f if lead == 0xf4 else 0xbf
		var good := 1
		while good < length and at + good < size and bytes[at + good] >= low and bytes[at + good] <= high:
			good += 1
			low = 0x80
			high = 0xbf
		if good != length:
			clean.append_array(bytes.slice(from, at))
			clean.append_array(PackedByteArray([0xef, 0xbf, 0xbd]))
			good = 1
			from = at + 1
		at += good
	if not from:
		return bytes.get_string_from_utf8()
	clean.append_array(bytes.slice(from))
	return clean.get_string_from_utf8()


func _init() -> void:
	add_child(_edit)
	_edit.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_edit.editable = false
	_edit.context_menu_enabled = false
	_edit.drag_and_drop_selection_enabled = false
	_edit.middle_mouse_paste_enabled = false
	_edit.gutters_draw_line_numbers = true
	_edit.add_theme_font_override("font", FONT)
	_edit.add_theme_color_override("font_readonly_color", UiTheme.IVORY)
	_edit.add_theme_color_override("line_number_color", UiTheme.BORDER_MUTED)
	_edit.add_theme_color_override("selection_color", Color(UiTheme.BRASS, 0.28))
	_edit.add_theme_stylebox_override("read_only", UiTheme.box(UiTheme.SURFACE_DEEP, UiTheme.BORDER_SUBTLE, 6))
	_edit.add_theme_stylebox_override("focus", StyleBoxEmpty.new())


func present(text: String, file_name: String, line: int) -> void:
	_edit.syntax_highlighter = _colors(file_name.get_extension().to_lower())
	_edit.text = text
	_line = clampi(line, 1, _edit.get_line_count()) - 1
	if line > 0:
		_edit.set_line_background_color(_line, Color(UiTheme.BRASS, 0.18))
	# The editor scrolls to its caret a frame after new text, before it knows its size, so we center after.
	_edit.set_caret_line(_line, false)
	_center()
	# The first layout comes at the end of the frame. Ours is reported after the editor has updated its scroll bar.
	resized.connect(_center, CONNECT_ONE_SHOT)


func _center() -> void:
	_edit.set_line_as_center_visible(_line)


static func _colors(extension: String) -> CodeHighlighter:
	var language: Array = LANGUAGES.get(ALIASES.get(extension, extension), [])
	if language.is_empty():
		return null
	var colors := CodeHighlighter.new()
	colors.number_color = UiTheme.RIM
	colors.symbol_color = UiTheme.IVORY
	colors.function_color = UiTheme.IVORY
	colors.member_variable_color = UiTheme.IVORY
	for opener: String in language[0]:
		colors.add_color_region(opener, "*/" if opener == "/*" else "", UiTheme.MUTED, opener != "/*")
	for quote: String in language[1]:
		colors.add_color_region(quote, quote, UiTheme.DANGER_BORDER) # With line_only, Godot ignores the closing quote.
	for word in str(language[2]).split(" "):
		colors.add_keyword_color(word, UiTheme.BRASS)
	return colors


## Keys never reach the editor through the interface, so scrolling and copying happen here.
func key_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_copy"):
		if _edit.has_selection():
			clipboard_set.call(_edit.get_selected_text())
		return
	var sideways := int(event.is_action_pressed("ui_right", true)) - int(event.is_action_pressed("ui_left", true))
	_edit.scroll_horizontal += sideways * 3 * _edit.get_theme_font_size("font_size")
	if event.is_action_pressed("ui_home"):
		_edit.scroll_horizontal = 0
	scroll_keys(event, _edit.get_v_scroll_bar(), 1, _edit.get_visible_line_count())


## The viewer's up and down keys, with a row and a page in the scroll bar's units.
static func scroll_keys(event: InputEvent, bar: ScrollBar, row: float, page: float) -> void:
	var rows := int(event.is_action_pressed("ui_down", true)) - int(event.is_action_pressed("ui_up", true))
	var pages := int(event.is_action_pressed("ui_page_down", true)) - int(event.is_action_pressed("ui_page_up", true))
	bar.value += rows * row + pages * page
	if event.is_action_pressed("ui_home"):
		bar.value = 0
	elif event.is_action_pressed("ui_end"):
		bar.value = bar.max_value
