extends Control

## Shows Markdown files with formatting in the file viewer, read only. It is not a full CommonMark
## parser: what it doesn't understand shows as written. The label gets the file's text only through
## add_text, never as BBCode, and nothing is loaded because of a file.

const Text = preload("text_renderer.gd")
const View = preload("res://core/terminal/terminal_view.gd")
const UiTheme = preload("res://core/ui/theme.gd")
const FONT := preload(View.FONT_PATH)
const EXTENSIONS: Array[String] = ["md", "markdown", "mdx"]
# Half the text view's limits: at those, building the page holds the frame for a second.
const MAX_BYTES := 512 * 1024
const MAX_LINES := 10_000
const MAX_DEPTH := 8 # Lists, quotes and emphasis inside each other. Deeper ones show as written.
const BOLD := 1
const ITALIC := 2
const STRIKE := 4
const CODE := 8
const IMAGE := 16
const COLUMN := 42 # The widest a line gets, in text sizes.
# A table over either limit shows as written: the label cuts off columns that don't fit, and each cell is slow.
const MAX_COLUMNS := 12
const MAX_CELLS := 10_000 # In all the tables of a file together.
const ROW_END := "\u2063" # Invisible in a table's last cell; a new line in copied text.
const HEADINGS: Array[float] = [1.6, 1.4, 1.2, 1.1, 1.0, 1.0]

static var _fence := RegEx.create_from_string("^(`{3,}(?=[^`]*$)|~{3,})")
static var _heading := RegEx.create_from_string("^(#{1,6})(?:[ \\t]+|$)(.*)$")
static var _closing := RegEx.create_from_string("(?:^|[ \\t])#+$")
static var _rule := RegEx.create_from_string("^([-*_])(?:[ \\t]*\\1){2,}[ \\t]*$")
static var _item := RegEx.create_from_string("^([-*+]|(\\d{1,9})[.)])(?:[ \\t]+|$)")
static var _task := RegEx.create_from_string("^\\[([ xX])\\](?:[ \\t]+|$)")
static var _delimiter := RegEx.create_from_string("^(?=.*\\|)\\|?[ \\t]*:?-+:?[ \\t]*(?:\\|[ \\t]*:?-+:?[ \\t]*)*\\|?$")
static var _html := RegEx.create_from_string("^<(?:!--|[!?/]?[A-Za-z][A-Za-z0-9-]*(?:[ \\t/>]|$))")
static var _tag := RegEx.create_from_string("\\G<[!?/]?[A-Za-z][A-Za-z0-9-]*+(?:\\s++[^\\s\"'=<>`/]++(?:\\s*+=\\s*+(?:\"[^\"]*+\"|'[^']*+'|[^\\s\"'=<>`]++))?)*+\\s*+/?>")
static var _special := RegEx.create_from_string("[\\\\`!\\[<*_~]|(?i:https?://)")
# \G holds a match to where the search starts.
static var _link := RegEx.create_from_string("\\G!?\\[((?:[^\\[\\]]++|\\[[^\\[\\]]*+\\])*+)\\]\\([ \\t]*(<[^<>\\n]*>|(?:[^\\s()]++|\\([^\\s()]*+\\))*+)(?:[ \\t]+(?:\"[^\"\\n]*\"|'[^'\\n]*'))?[ \\t]*\\)")
static var _angle := RegEx.create_from_string("\\G<((?i:https?)://[^\\s<>]*)>")
static var _bare := RegEx.create_from_string("\\G(?i:https?)://[^\\s<]+")

## A Control sends theme_changed before it reads the new theme. Its script hears of it afterwards.
class Page extends RichTextLabel:
	signal restyled


	func _notification(what: int) -> void:
		if what == NOTIFICATION_THEME_CHANGED:
			restyled.emit()


# Tests swap these so they never open a browser or touch the host clipboard.
var open_url: Callable = func(url: String) -> Error: return OS.shell_open(url)
var clipboard_set := func(text: String) -> void: DisplayServer.clipboard_set(text)
var _page := Page.new()
var _box := UiTheme.box(UiTheme.SURFACE_DEEP, UiTheme.BORDER_SUBTLE, 16)
var _blocks: Array = []
var _size := 0 # The text size the page was built at.


static func takes(info: Dictionary) -> bool:
	return Text.takes(info) and str(info.name).get_extension().to_lower() in EXTENSIONS


static func label() -> String:
	return "Formatted"


static func shows_lines() -> bool:
	return false


## Runs on a worker thread. `content` is a list of blocks, with the text renderer's note.
static func decode(bytes: PackedByteArray) -> Dictionary:
	var result := Text.decode(bytes, MAX_BYTES, MAX_LINES)
	if result.has("content"):
		var lines := str(result.content).split("\n")
		var blocks: Array = []
		var start := 0
		if lines[0] == "---":
			for i in range(1, lines.size()):
				if lines[i] in ["---", "..."]:
					blocks.append({"type":"code", "text":"\n".join(lines.slice(1, i))})
					start = i + 1
					break
		blocks.append_array(_parse(lines.slice(start), 0, {"cells":MAX_CELLS}))
		result.content = blocks
	return result


## `room` holds the table cells the file still has.
static func _parse(lines: PackedStringArray, depth: int, room: Dictionary) -> Array:
	var out: Array = []
	var paragraph: Array = []
	var at := 0
	while at < lines.size():
		var line: String = lines[at]
		var found: Array = [] if line.strip_edges().is_empty() else _block(lines, at, depth, not paragraph.is_empty(), room)
		if found.is_empty() and not line.strip_edges().is_empty():
			paragraph.append(line)
			at += 1
			continue
		_end_paragraph(paragraph, out)
		if found.is_empty():
			at += 1
			continue
		var block: Dictionary = found[0]
		at = found[1]
		# A numbered list counts on from its first number, whatever the next ones say.
		if block.type == "item" and out and out[-1].type == "item":
			var before: String = out[-1].marker
			var marker: String = block.marker
			# Another delimiter starts another list.
			if before.left(-1).is_valid_int() and marker.left(-1).is_valid_int() and before.right(1) == marker.right(1):
				block.marker = str(before.to_int() + 1) + marker.right(1)
		out.append(block)
	_end_paragraph(paragraph, out)
	return out


static func _end_paragraph(lines: Array, out: Array) -> void:
	if lines.is_empty():
		return
	var parts := PackedStringArray()
	for i in lines.size():
		var line := str(lines[i]).strip_edges(true, false)
		var last := i == lines.size() - 1
		if not last and line.ends_with("\\"):
			parts.append(line.trim_suffix("\\") + "\n")
		elif not last and line.ends_with("  "):
			parts.append(line.strip_edges(false) + "\n")
		else:
			parts.append(line.strip_edges(false) + ("" if last else " "))
	out.append({"type":"paragraph", "spans":_spans("".join(parts))})
	lines.clear()


## The block that starts at a line that is not blank, and the line after it. Empty for plain text.
static func _block(lines: PackedStringArray, at: int, depth: int, in_paragraph: bool, room: Dictionary) -> Array:
	var line: String = lines[at]
	var indent := _indent(line)
	var body := line.strip_edges(true, false)
	var end := at + 1
	if indent >= 4:
		if in_paragraph:
			return []
		var last := at
		while end < lines.size() and (_indent(lines[end]) >= 4 or lines[end].strip_edges().is_empty()):
			if not lines[end].strip_edges().is_empty():
				last = end
			end += 1
		var code := Array(lines.slice(at, last + 1)).map(func(row: String) -> String: return _dedent(row, 4))
		return [{"type":"code", "text":"\n".join(code)}, last + 1]
	var found := _fence.search(body)
	if found:
		var fence := found.get_string()
		var code := PackedStringArray()
		while end < lines.size():
			var close: String = lines[end].strip_edges()
			if _indent(lines[end]) < 4 and close.begins_with(fence) and close.count(fence[0]) == close.length():
				end += 1
				break
			code.append(_dedent(lines[end], indent))
			end += 1
		return [{"type":"code", "text":"\n".join(code)}, end]
	found = _heading.search(body)
	if found:
		var title := _closing.sub(found.get_string(2).strip_edges(), "").strip_edges()
		return [{"type":"heading", "level":found.get_string(1).length(), "spans":_spans(title)}, end]
	if _rule.search(body):
		return [{"type":"rule"}, end]
	if depth < MAX_DEPTH and body.begins_with(">"):
		var inner := PackedStringArray()
		end = at
		while end < lines.size() and _indent(lines[end]) < 4 and lines[end].strip_edges().begins_with(">"):
			inner.append(lines[end].strip_edges(true, false).substr(1).trim_prefix(" "))
			end += 1
		return [{"type":"quote", "blocks":_parse(inner, depth + 1, room)}, end]
	if depth < MAX_DEPTH:
		found = _item.search(body)
		# Text that wraps onto a number or a lone dash is not a list.
		if found and not (in_paragraph and (found.get_string(2) not in ["", "1"] or found.get_end() == body.length())):
			return _list_item(lines, at, depth, found, room)
	if body.contains("|") and end < lines.size() and _delimiter.search(lines[end].strip_edges()):
		var rows: Array = [_cells(line)]
		var header: Array = rows[0]
		if header.size() == _cells(lines[end]).size():
			end += 1
			while end < lines.size() and lines[end].contains("|"):
				rows.append(_cells(lines[end]))
				end += 1
			var columns := 0
			for row: Array in rows:
				columns = maxi(columns, row.size())
			var cells := columns * rows.size()
			var left: int = room.cells
			if columns > MAX_COLUMNS or cells > left:
				return [{"type":"raw", "text":"\n".join(lines.slice(at, end))}, end]
			room.cells = left - cells
			# A row with more cells than the header widens the table, so none of its text goes.
			for row: Array in rows:
				while row.size() < columns:
					row.append("")
				for i in columns:
					var cell: String = row[i]
					row[i] = _spans(cell)
			return [{"type":"table", "rows":rows}, end]
		end = at + 1
	if not in_paragraph and _html.search(body):
		while end < lines.size() and not lines[end].strip_edges().is_empty():
			end += 1
		return [{"type":"raw", "text":"\n".join(lines.slice(at, end))}, end]
	return []


static func _list_item(lines: PackedStringArray, at: int, depth: int, found: RegExMatch, room: Dictionary) -> Array:
	var line: String = lines[at]
	var indent := _indent(line)
	var body := line.strip_edges(true, false)
	var marker := found.get_string(1)
	var gap := found.get_end() - marker.length()
	# Where the item's text starts. More than four spaces make it code instead.
	var width := marker.length() + (gap if gap >= 1 and gap <= 4 else 1)
	var first := body.substr(width)
	width += indent
	var shown := marker if found.get_string(2) else "•"
	var task := _task.search(first)
	if task:
		shown = "☐" if task.get_string(1) == " " else "☒"
		first = first.substr(task.get_end())
	var inner := PackedStringArray([first])
	var end := at + 1
	while end < lines.size():
		var next: String = lines[end]
		var deep := _indent(next)
		var text := next.strip_edges(true, false)
		if text.is_empty():
			var after := end + 1
			while after < lines.size() and lines[after].strip_edges().is_empty():
				after += 1
			# Blank lines are the item's only when more of it follows.
			if after == lines.size() or _indent(lines[after]) < width:
				break
			while end < after:
				inner.append("")
				end += 1
			continue
		if deep >= width:
			inner.append(_dedent(next, width))
		elif deep >= indent + 2 and _item.search(text):
			inner.append(_dedent(next, deep)) # A list under a number is often indented too little.
		elif inner[-1] and not _fence.search(inner[-1].strip_edges()) and not _item.search(text) and not text.begins_with(">") and _block(lines, end, MAX_DEPTH, true, {"cells":0}).is_empty():
			inner.append(text)
		else:
			break
		end += 1
	return [{"type":"item", "marker":shown, "blocks":_parse(inner, depth + 1, room)}, end]


static func _indent(line: String) -> int:
	var columns := 0
	for character in line:
		if character == " ":
			columns += 1
		elif character == "\t":
			columns += 4 - columns % 4
		else:
			break
	return columns


static func _dedent(line: String, columns: int) -> String:
	var at := 0
	var gone := 0
	while at < line.length() and gone < columns and line[at] in [" ", "\t"]:
		gone += 4 - gone % 4 if line[at] == "\t" else 1
		at += 1
	return " ".repeat(maxi(gone - columns, 0)) + line.substr(at)


static func _cells(line: String) -> Array:
	var row := line.strip_edges().replace("\\|", "\u001f").trim_prefix("|").trim_suffix("|")
	return Array(row.split("|")).map(func(cell: String) -> String: return cell.replace("\u001f", "|").strip_edges())


## Runs of text as [text, style] or, for a link, [text, style, url].
static func _spans(text: String) -> Array:
	var out: Array = []
	_inline(text, 0, "", out, 0)
	return out


static func _add(out: Array, text: String, style: int, url: String) -> void:
	if text.is_empty():
		return
	var span: Array = [text, style, url] if url else [text, style]
	var last: Array = out[-1] if out else []
	if last and last.slice(1) == span.slice(1):
		last[0] += text
	else:
		out.append(span)


static func _inline(text: String, style: int, url: String, out: Array, depth: int) -> void:
	var from := 0 # The start of the plain text not yet added.
	var at := 0
	var unclosed := {} # Delimiters with no closer further on, so the rest of the text isn't searched again.
	while true:
		var special := _special.search(text, at)
		if not special:
			break
		at = special.get_start()
		var character := text[at]
		match character:
			"\\":
				if at + 1 < text.length() and "!\"#$%&'()*+,-./:;<=>?@[\\]^_`{|}~".contains(text[at + 1]):
					_add(out, text.substr(from, at - from), style, url)
					from = at + 1
					at += 2
				else:
					at += 1
			"`":
				var run := _run(text, at)
				var close := _code_end(text, at + run, run, unclosed)
				if close < 0:
					at += run
					continue
				_add(out, text.substr(from, at - from), style, url)
				var code := text.substr(at + run, close - at - run).replace("\n", " ")
				if code.begins_with(" ") and code.ends_with(" ") and code.strip_edges():
					code = code.substr(1, code.length() - 2)
				_add(out, code, style | CODE, url)
				at = close + run
				from = at
			"!", "[":
				var link := _link.search(text, at)
				# A link holds pictures, but no other link.
				if not link or (character == "[" and url) or depth >= MAX_DEPTH:
					at += 1
					continue
				_add(out, text.substr(from, at - from), style, url)
				var words := link.get_string(1)
				var target := link.get_string(2).trim_prefix("<").trim_suffix(">")
				if character == "!":
					_add(out, "Image: %s(%s)" % [words + " " if words else "", target], style | IMAGE, url)
				else:
					_inline(words if words else target, style, target, out, depth + 1)
				at = link.get_end()
				from = at
			"<":
				var angle := _angle.search(text, at)
				if not angle or url:
					# A tag is plain text as a whole: nothing inside it is formatting or a link.
					var tag_end := _tag_end(text, at, unclosed)
					at = at + 1 if tag_end < 0 else tag_end
					continue
				_add(out, text.substr(from, at - from), style, url)
				_add(out, angle.get_string(1), style, angle.get_string(1))
				at = angle.get_end()
				from = at
			"*", "_", "~":
				var run := _run(text, at)
				var close := -1
				if depth < MAX_DEPTH and (run == 2 if character == "~" else run <= 3) and at + run < text.length() \
						and not text[at + run] in [" ", "\n", "\t"] and not (character == "_" and at and _is_word(text[at - 1])):
					close = _closer(text, at + run, character, run, unclosed)
				if close < 0:
					at += run
					continue
				_add(out, text.substr(from, at - from), style, url)
				var added := STRIKE if character == "~" else ITALIC if run == 1 else BOLD if run == 2 else BOLD | ITALIC
				_inline(text.substr(at + run, close - at - run), style | added, url, out, depth + 1)
				at = close + run
				from = at
			_:
				var bare := _bare.search(text, at)
				if not bare or url or (at and _is_word(text[at - 1])):
					at += 1
					continue
				var address := _trim_address(bare.get_string())
				_add(out, text.substr(from, at - from), style, url)
				_add(out, address, style, address)
				at += address.length()
				from = at
	_add(out, text.substr(from), style, url)


# Punctuation that ends a sentence, or closes a bracket around the address, is not part of it.
static func _trim_address(address: String) -> String:
	var open := address.count("(")
	var closed := address.count(")")
	var end := address.length()
	while end > 0 and (".,:;!?'\"*_~".contains(address[end - 1]) or (address[end - 1] == ")" and closed > open)):
		if address[end - 1] == ")":
			closed -= 1
		end -= 1
	return address.left(end)


static func _is_word(character: String) -> bool:
	return character.to_upper() != character.to_lower() or character.is_valid_int()


static func _run(text: String, at: int) -> int:
	var end := at + 1
	while end < text.length() and text[end] == text[at]:
		end += 1
	return end - at


static func _code_end(text: String, from: int, run: int, unclosed: Dictionary) -> int:
	var key := "`%d" % run
	var at := -1 if unclosed.has(key) else text.find("`", from)
	while at >= 0:
		var length := _run(text, at)
		if length == run:
			return at
		at = text.find("`", at + length)
	unclosed[key] = true
	return -1


## Where the HTML tag or comment at `at` ends, or -1.
static func _tag_end(text: String, at: int, unclosed: Dictionary) -> int:
	if text.substr(at, 4) == "<!--":
		var close := -1 if unclosed.has("<!--") else text.find("-->", at + 4)
		if close < 0:
			unclosed["<!--"] = true
			return -1
		return close + 3
	var tag := _tag.search(text, at)
	return tag.get_end() if tag else -1


## Where the delimiter that closes a run of emphasis starts, or -1.
static func _closer(text: String, from: int, character: String, run: int, unclosed: Dictionary) -> int:
	var key := character + str(run)
	var at := text.length() if unclosed.has(key) else from
	while at < text.length():
		if text[at] == "\\":
			at += 2
		elif text[at] == "`":
			var ticks := _run(text, at)
			var close := _code_end(text, at + ticks, ticks, unclosed)
			at = at + ticks if close < 0 else close + ticks
		elif text[at] == "<":
			var tag_end := _tag_end(text, at, unclosed)
			at = at + 1 if tag_end < 0 else tag_end
		elif text[at] == character:
			var length := _run(text, at)
			# A run of three also closes a shorter one, with another closing inside it.
			if (length == run or (length == 3 and run < 3 and character != "~")) and not text[at - 1] in [" ", "\n", "\t"] \
					and not (character == "_" and at + length < text.length() and _is_word(text[at + length])):
				return at + length - run
			at += length
		else:
			at += 1
	unclosed[key] = true
	return -1


func _init() -> void:
	add_child(_page)
	_page.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_page.selection_enabled = true
	_page.drag_and_drop_selection_enabled = false
	_page.add_theme_font_override("mono_font", FONT)
	_page.add_theme_color_override("default_color", UiTheme.IVORY)
	_page.add_theme_color_override("selection_color", Color(UiTheme.BRASS, 0.28))
	_page.add_theme_stylebox_override("normal", _box)
	_page.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	_page.meta_clicked.connect(_follow)
	resized.connect(_fit)
	_page.restyled.connect(_build)


func present(blocks: Array, _file_name: String, _line: int) -> void:
	_blocks = blocks
	_size = 0
	_build()


# Heading sizes are set in pixels, so the page is built again when the text size changes.
func _build() -> void:
	var font_size := _page.get_theme_font_size("normal_font_size")
	if _blocks.is_empty() or font_size == _size:
		return
	_size = font_size
	_fit()
	_page.clear()
	_render(_blocks, false)


# From this view's width: the label itself can't be narrower than its margins.
func _fit() -> void:
	var margin := maxf(16, roundf((size.x - COLUMN * _size) / 2))
	_box.content_margin_left = margin
	_box.content_margin_right = margin


func _render(blocks: Array, in_item: bool) -> void:
	var listed := in_item
	for i in blocks.size():
		var block: Dictionary = blocks[i]
		# A blank line between blocks, but not between the items of a list.
		if i and not (block.type == "item" and listed):
			_page.newline()
		listed = in_item or block.type == "item"
		match block.type:
			"paragraph":
				var spans: Array = block.spans
				_write(spans, 0)
				_page.newline()
			"heading":
				var level: int = block.level
				var spans: Array = block.spans
				_page.push_font_size(roundi(_size * HEADINGS[level - 1]))
				_page.push_color(UiTheme.BRASS if level <= 2 else UiTheme.IVORY)
				_write(spans, BOLD)
				_page.pop()
				_page.pop()
				_page.newline()
			"code":
				_page.push_table(1)
				_page.push_cell()
				_page.set_cell_row_background_color(UiTheme.INK, UiTheme.INK)
				_page.set_cell_padding(Rect2(10, 6, 10, 6))
				_page.push_mono()
				_page.add_text(str(block.text))
				_page.pop()
				_page.pop()
				_page.pop()
				_page.newline()
			"raw":
				_page.add_text(str(block.text))
				_page.newline()
			"rule":
				_page.add_hr(100, 1, UiTheme.BORDER_MUTED)
				_page.newline()
			"item":
				var inner: Array = block.blocks
				_page.push_indent(1)
				_page.add_text(str(block.marker) + " ")
				_render(inner, true)
				if inner.is_empty():
					_page.newline()
				_page.pop()
			"quote":
				var inner: Array = block.blocks
				_page.push_indent(1)
				_page.push_color(UiTheme.MUTED)
				_render(inner, false)
				_page.pop()
				_page.pop()
			"table":
				var rows: Array = block.rows
				var header: Array = rows[0]
				_page.push_table(header.size())
				for r in rows.size():
					var row: Array = rows[r]
					for c in row.size():
						var cell: Array = row[c]
						_page.push_cell()
						_page.set_cell_border_color(UiTheme.BORDER_SUBTLE)
						_page.set_cell_padding(Rect2(8, 3, 8, 3))
						_write(cell, BOLD if r == 0 else 0)
						# Copied cells would run together without these.
						_page.add_text("\t" if c + 1 < row.size() else ROW_END if r + 1 < rows.size() else "")
						_page.pop()
				_page.pop()
				_page.newline()


func _write(spans: Array, base: int) -> void:
	for i in spans.size():
		var span: Array = spans[i]
		var style: int = span[1] | base
		var url: String = span[2] if span.size() > 2 else ""
		var web := View.safe_url(url)
		var pushed := 0
		if web:
			_page.push_color(UiTheme.BRASS)
			_page.push_meta(url, RichTextLabel.META_UNDERLINE_ALWAYS, url)
			pushed += 2
		if style & IMAGE:
			_page.push_color(UiTheme.MUTED)
			pushed += 1
		if style & STRIKE:
			_page.push_strikethrough()
			pushed += 1
		if style & CODE:
			_page.push_mono()
			_page.push_bgcolor(UiTheme.INPUT)
			pushed += 2
		elif style & (BOLD | ITALIC):
			if style & BOLD and style & ITALIC:
				_page.push_bold_italics()
			elif style & BOLD:
				_page.push_bold()
			else:
				_page.push_italics()
			pushed += 1
		_page.add_text(str(span[0]))
		for _i in pushed:
			_page.pop()
		# A link that doesn't open shows where it points.
		var next: Array = spans[i + 1] if i + 1 < spans.size() else []
		var last: bool = next.size() < 3 or next[2] != url
		if url and not web and last and url != span[0]:
			_page.push_color(UiTheme.MUTED)
			_page.add_text(" (%s)" % url)
			_page.pop()


func _follow(target: Variant) -> void:
	if target is String and View.safe_url(str(target)):
		open_url.call(target)


## Keys never reach the label through the interface, so scrolling and copying happen here.
func key_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_copy"):
		var selected := _page.get_selected_text()
		if selected:
			clipboard_set.call(selected.replace(ROW_END, "\n"))
		return
	Text.scroll_keys(event, _page.get_v_scroll_bar(), 2.0 * _size, _page.size.y - 2 * _size)
