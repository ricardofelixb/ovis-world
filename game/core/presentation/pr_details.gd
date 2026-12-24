extends MarginContainer

## The print on the back of a picked-up pull request card. It keeps one layout
## while reads arrive, and leaves out what this Ovis can't tell.

const UiTheme = preload("res://core/ui/theme.gd")
const WIDTH := 880
## With a description, and without one.
const FULL_HEIGHT := 560
const FACTS_HEIGHT := 336
const TITLE_SIZE := 24
const TITLE_LINES := 2
const TITLE_WIDTH := 750.0
## Room for the stamp beside the title.
const STAMPED_WIDTH := 556.0
const LINE_SCROLL := 66
const NAME_LINES := 3
const STATES := {"ready":"Ready to merge", "blocked":"Blocked", "waiting":"Not ready yet", "draft":"Draft", "merged":"Merged",
	"checks_failed":"Checks failed", "changes_requested":"Changes requested", "conflicts":"Has conflicts",
	"checks":"Waiting on checks", "review":"Waiting on review"}
const REVIEWS := {"approved":"Approved", "changes_requested":"Changes requested", "required":"Review required"}
const AGES := [[31536000, "year"], [2592000, "month"], [86400, "day"], [3600, "hour"], [60, "minute"]]

var number := _label(20, UiTheme.BRASS)
var state := _label(18, UiTheme.IVORY)
var title := _label(TITLE_SIZE, UiTheme.IVORY)
var body := _label(16, UiTheme.IVORY)
var status := _label(14, UiTheme.TEXT_SOFT)
var facts := {}
var full := false
var threads_view := false
var _has_threads := false
var _scroll := ScrollContainer.new()
var _doc := VBoxContainer.new()
var _threads_box := VBoxContainer.new()
var _threads_rule: ColorRect
var _threads_heading := _label(13, UiTheme.BRASS)
var _threads_list := VBoxContainer.new()
var _split := BoxContainer.new()
var _side := BoxContainer.new()
var _grid := GridContainer.new()
var _checks := VBoxContainer.new()
var _failing := _label(14, UiTheme.TEXT_SOFT)
var _open := HBoxContainer.new()
var _step_hint := HBoxContainer.new()
var _threads_hint := HBoxContainer.new()
var _threads_hint_label: Label
var _keys: Array[Label] = []


func _init() -> void:
	theme = UiTheme.make_theme(16)
	mouse_filter = MOUSE_FILTER_IGNORE
	for side: String in ["left", "right"]:
		add_theme_constant_override("margin_" + side, 30)
	add_theme_constant_override("margin_top", 24)
	add_theme_constant_override("margin_bottom", 20)
	var column := _box(VBoxContainer.new(), 12)
	add_child(column)
	column.add_child(_header())
	column.add_child(_rule())
	column.add_child(_split)
	_split.size_flags_vertical = SIZE_EXPAND_FILL
	_box(_split, 28)
	_split.add_child(_scroll)
	_scroll.size_flags_horizontal = SIZE_EXPAND_FILL
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.add_child(_doc)
	_box(_doc, 12)
	_doc.size_flags_horizontal = SIZE_EXPAND_FILL
	_doc.add_child(body)
	body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.size_flags_horizontal = SIZE_EXPAND_FILL
	body.add_theme_constant_override("line_spacing", 4)
	_doc.add_child(_threads_box)
	_box(_threads_box, 8)
	_threads_box.size_flags_horizontal = SIZE_EXPAND_FILL
	_threads_rule = _rule()
	_threads_box.add_child(_threads_rule)
	_threads_box.add_child(_threads_heading)
	_box(_threads_list, 10)
	_threads_list.size_flags_horizontal = SIZE_EXPAND_FILL
	_threads_box.add_child(_threads_list)
	_threads_box.hide()
	_split.add_child(_side)
	_box(_side, 14)
	for id: String in ["review", "threads", "changes", "opened", "author", "branch"]:
		_grid.add_child(_fact(id))
	_grid.add_theme_constant_override("v_separation", 14)
	_grid.add_theme_constant_override("h_separation", 28)
	_side.add_child(_grid)
	_fact("checks", _checks)
	_side.add_child(_checks)
	_checks.add_child(_failing)
	_failing.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	column.add_child(_footer())


static func _label(size: int, ink: Color) -> Label:
	var label := Label.new()
	label.auto_translate_mode = AUTO_TRANSLATE_MODE_DISABLED
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", ink)
	return label


static func _box(box: BoxContainer, gap: int) -> BoxContainer:
	box.add_theme_constant_override("separation", gap)
	return box


func _rule() -> ColorRect:
	var rule := ColorRect.new()
	rule.color = Color(UiTheme.RIM, 0.8)
	rule.custom_minimum_size.y = 1
	return rule


# The lamp is part of the card, to the left of these lines.
func _header() -> Control:
	var lines := _box(VBoxContainer.new(), 2)
	var top := _box(HBoxContainer.new(), 14)
	top.add_child(number)
	top.add_child(state)
	state.size_flags_vertical = SIZE_SHRINK_END
	lines.add_child(top)
	lines.add_child(title)
	title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	title.max_lines_visible = TITLE_LINES
	title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	title.size_flags_horizontal = SIZE_SHRINK_BEGIN
	var inset := MarginContainer.new()
	inset.add_theme_constant_override("margin_left", 66)
	inset.add_child(lines)
	return inset


func _fact(id: String, block := VBoxContainer.new()) -> VBoxContainer:
	_box(block, 0)
	block.custom_minimum_size.x = 236
	var heading := _label(13, UiTheme.RIM.lightened(0.25))
	heading.text = id.capitalize()
	block.add_child(heading)
	var value := _label(16, UiTheme.IVORY)
	value.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	block.add_child(value)
	facts[id] = value
	return block


func _footer() -> HBoxContainer:
	var row := HBoxContainer.new()
	_box(row, 18)
	status.size_flags_horizontal = SIZE_EXPAND_FILL
	row.add_child(status)
	_threads_hint_label = _add_hint(row, _threads_hint, "T", "Threads")
	_threads_hint.hide()
	_add_hint(row, _step_hint, "← →", "Next")
	_step_hint.hide()
	for hint: Array in [["Open on GitHub", _open], ["Put back", HBoxContainer.new()]]:
		var caption: String = hint[0]
		var pair: HBoxContainer = hint[1]
		var key := _hint_key(pair, "", caption)
		_keys.append(key)
		row.add_child(pair)
	return row


func _add_hint(row: HBoxContainer, pair: HBoxContainer, key_text: String, caption: String) -> Label:
	_hint_key(pair, key_text, caption)
	row.add_child(pair)
	return pair.get_child(1) as Label


func _hint_key(pair: HBoxContainer, key_text: String, caption: String) -> Label:
	_box(pair, 8)
	var key := _label(13, UiTheme.INK)
	key.text = key_text
	key.add_theme_stylebox_override("normal", UiTheme._padded_box(UiTheme.BRASS, UiTheme.RIM, 7, 2))
	pair.add_child(key)
	var words := _label(14, UiTheme.IVORY)
	words.text = caption
	pair.add_child(words)
	return key


static func state_words(card: Dictionary) -> String:
	var base: String = STATES.get(card.get("reason", ""), STATES.get(card.get("state"), ""))
	if card.get("review_requested", false) and card.get("state") != "merged":
		if card.get("state") == "blocked" and STATES.has(card.get("reason", "")):
			return "%s · Your review" % base
		return "Review requested"
	return base


static func ago(opened_at: float, now: float) -> String:
	var seconds := maxf(0, now - opened_at / 1000)
	for step: Array in AGES:
		var span: int = step[0]
		var count := floori(seconds / span)
		if count > 0:
			return "%d %s%s ago" % [count, step[1], "" if count == 1 else "s"]
	return "Just now"


static func _count_checks(checks: Dictionary) -> String:
	var parts := PackedStringArray()
	for outcome: String in ["failed", "running", "passed"]:
		var count: int = checks.get(outcome, 0)
		if count:
			parts.append("%d %s" % [count, outcome])
	return " · ".join(parts) if parts else "None"


func card_size() -> Vector2i:
	return Vector2i(WIDTH, FULL_HEIGHT if full else FACTS_HEIGHT)


## Prints the card and what is known about it. No detail means that the first answer is on its way.
func show_card(card: Dictionary, detail: Dictionary, keys: Array[String], multi := false) -> void:
	number.text = "#%d" % card.number
	state.text = state_words(card)
	title.text = card.title
	var width := STAMPED_WIDTH if card.state == "merged" else TITLE_WIDTH
	var font := title.get_theme_font("font")
	var line := font.get_height(TITLE_SIZE)
	var text_height := font.get_multiline_string_size(title.text, HORIZONTAL_ALIGNMENT_LEFT, width, TITLE_SIZE, TITLE_LINES,
		TextServer.BREAK_MANDATORY | TextServer.BREAK_WORD_BOUND | TextServer.BREAK_ADAPTIVE).y
	title.custom_minimum_size = Vector2(width, line * (2 if text_height > line * 1.5 else 1))
	var reading: bool = detail.get("reading", detail.is_empty())
	status.text = "Reading from GitHub…" if reading else "Couldn't read everything from GitHub" if detail.get("failed", false) else ""
	_print_body(detail, reading)
	_print_threads(detail)
	_print_facts(detail, reading)
	_apply_threads_mode()
	_step_hint.visible = multi
	_threads_hint.visible = _has_threads
	_open.modulate.a = 1.0 if detail.get("url") else 0.4
	for i in _keys.size():
		_keys[i].text = keys[i]


## Settles the card's shape before anything is read, so that nothing moves later.
## With a description the facts stand beside it. Without one they fill the card.
func arrange(with_body: bool) -> void:
	full = with_body
	threads_view = false
	_scroll.visible = full
	_side.visible = true
	body.visible = true
	_side.vertical = full
	_side.size_flags_horizontal = SIZE_SHRINK_END if full else SIZE_EXPAND_FILL
	_grid.columns = 1 if full else 2
	_side.move_child(_checks, 1 if full else 0)
	_side.add_theme_constant_override("separation", 14 if full else 28)


func toggle_threads() -> bool:
	if not _has_threads:
		return false
	if full:
		var target := roundi(_threads_box.position.y)
		_scroll.scroll_vertical = 0 if _scroll.scroll_vertical >= target - 8 and target > 0 else target
		return true
	threads_view = not threads_view
	_scroll.scroll_vertical = 0
	_apply_threads_mode()
	return true


func _apply_threads_mode() -> void:
	if not _has_threads:
		threads_view = false
	if full:
		_scroll.visible = true
		_side.visible = true
		body.visible = true
		_threads_rule.visible = true
		_threads_box.visible = _has_threads
		_threads_hint_label.text = "Threads"
	else:
		_scroll.visible = threads_view
		_side.visible = not threads_view
		body.visible = false
		_threads_rule.visible = false
		_threads_box.visible = threads_view
		_threads_hint_label.text = "Facts" if threads_view else "Threads"


func _print_threads(detail: Dictionary) -> void:
	var items: Array = detail.get("review_threads", [])
	_has_threads = not items.is_empty()
	for child in _threads_list.get_children():
		child.free()
	if not _has_threads:
		return
	var raw_total: int = detail.get("threads", items.size())
	var total := maxi(raw_total, items.size())
	_threads_heading.text = "UNRESOLVED THREADS (%d)" % total
	for item: Dictionary in items:
		var entry := _box(VBoxContainer.new(), 2)
		entry.size_flags_horizontal = SIZE_EXPAND_FILL
		var loc := str(item.get("path", ""))
		if item.has("line"):
			var line_no: int = item.line
			loc += ":%d" % line_no
		if item.has("author"):
			loc += " · %s" % str(item.author)
		if item.has("comments"):
			var comment_count: int = item.comments
			loc += " · %d comments" % comment_count
		var meta := _label(13, UiTheme.BRASS)
		meta.text = loc
		meta.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		meta.size_flags_horizontal = SIZE_EXPAND_FILL
		entry.add_child(meta)
		var comment := _label(15, UiTheme.IVORY)
		comment.text = str(item.get("body", ""))
		comment.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		comment.size_flags_horizontal = SIZE_EXPAND_FILL
		entry.add_child(comment)
		_threads_list.add_child(entry)


func _print_body(detail: Dictionary, reading: bool) -> void:
	var text: String = detail.get("body", "")
	var quiet := text.is_empty()
	if quiet and detail.has("body"):
		text = "No description"
	elif quiet and reading:
		text = "…"
	if body.text != text:
		body.text = text
		_scroll.scroll_vertical = 0
	body.modulate.a = 0.6 if quiet else 1.0


func _print_facts(detail: Dictionary, reading: bool) -> void:
	var values := {}
	if detail.get("review") in REVIEWS:
		values.review = REVIEWS[detail.review]
	if detail.has("threads"):
		values.threads = "%d unresolved" % detail.threads if detail.threads else "None unresolved"
	if detail.has("additions") and detail.has("deletions"):
		values.changes = "+%d −%d" % [detail.additions, detail.deletions]
		if detail.has("files"):
			values.changes += " in %d file%s" % [detail.files, "" if detail.files == 1 else "s"]
	if detail.has("opened_at"):
		var opened_at: float = detail.opened_at
		values.opened = ago(opened_at, Time.get_unix_time_from_system())
		if detail.has("author"):
			values.opened += " by %s" % detail.author
	elif detail.has("author") and not (full and reading):
		values.author = detail.author
	# Beside a description there is no room for it.
	if not full and detail.has("head") and detail.has("base"):
		values.branch = "%s into %s" % [detail.head, detail.base]
	var checks: Dictionary = detail.get("checks", {})
	if checks:
		values.checks = _count_checks(checks)
	var names: Array = checks.get("names", [])
	var failed: int = checks.get("failed", 0)
	if failed > NAME_LINES:
		names = names.slice(0, NAME_LINES - 1)
	var more := failed - names.size()
	_failing.text = "\n".join(names)
	if more > 0:
		_failing.text += "\nand %d more" % more
	_failing.visible = not names.is_empty()
	# A running read holds the place of what it always brings. The first answer tells which other rows there are.
	var due := ["threads", "checks"] + (["changes", "opened"] if full else ["branch"]) if detail else []
	for id: String in facts:
		var value: Label = facts[id]
		value.text = values.get(id, "…")
		value.get_parent_control().visible = values.has(id) or (reading and id in due)


func scroll(lines: float) -> void:
	_scroll.scroll_vertical += roundi(lines * LINE_SCROLL)


func scroll_page(pages: float) -> void:
	_scroll.scroll_vertical += roundi(pages * (_scroll.size.y - LINE_SCROLL / 2.0))
