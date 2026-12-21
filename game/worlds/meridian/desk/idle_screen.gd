extends Node2D

## Borderless walking-distance preview on terminal paper. The desk already
## names the pane and shows state, so the glass carries an actionable alert
## and relative age tag, a dimmed latest user prompt, the agent's latest
## short update and one recognizable command.

const TerminalView = preload("res://core/terminal/terminal_view.gd")

const PAPER := TerminalView.PAPER
const INK := TerminalView.INK
const INK_SOFT := Color("a9bac6")
const MUTED := Color("7d91a0")
const DIVIDER := Color("293a47")
const AMBER := Color("ffad51")
const GOLD := Color("ffcb75")
const MINT := Color("98e5ce")
const MAX_TEXT_CHARS := 520
const MAX_PROMPT_CHARS := 200
const MAX_SNIPPET_CHARS := 160
## Nine lines and both bands leave 87 units above and below on the 1920x1080 canvas.
const MAIN_SIZE := 64
const ALERT_SIZE := 52
const AGE_SIZE := 48
const PROMPT_SIZE := 48
const COMMAND_SIZE := 56
const MARGIN := 72.0
const TEXT_WIDTH := 1920.0 - 2 * MARGIN
const LINE_STEP := 82.0
const PROMPT_STEP := 62.0
const PROMPT_GAP := 20.0
const BAND := 84.0
const ALERT_BASELINE := 56.0
const PROMPT_BASELINE := 43.0
const MAIN_BASELINE := 60.0
const COMMAND_BASELINE := 62.0
const MAX_LINES := 9
const PROMPT_MAX_LINES := 2
const BODY_HEIGHT := MAX_LINES * LINE_STEP

static var _ansi := RegEx.create_from_string(r"\x1b(?:\[[0-?]*[ -/]*[@-~]|\][^\x07\x1b]*(?:\x07|\x1b\\))")
static var _ws := RegEx.create_from_string(r"[\s\p{Cc}\p{Cf}\p{Zl}\p{Zp}]+")
# Only shell prefixes get a prompt. Tool labels are fixed, never arguments.
static var _tool := RegEx.create_from_string(r"^(?:Read file|Edit file|Search files|Web search|1 tool call|1 command|(?:[2-9]|[1-9][0-9]{1,3}) (?:tool calls|commands))\z")
static var _command := RegEx.create_from_string(r"^(?:git (?:diff|status|log|show|add|commit|fetch|pull|push|branch|switch|checkout|merge|rebase)|(?:bun|npm|pnpm|yarn) (?:test|install|build)|cargo (?:build|test|check|fmt)|go (?:build|test)|pytest|rg|ls|make|godot)\z")
static var _mono: Font
static var _sans: Font

var alert := ""
var age := ""
var prompt := ""
var prompt_lines := PackedStringArray()
var text := "Vacant"
var command := ""
var lines := PackedStringArray(["Vacant"])

var _fallback := "Vacant"
var _offline := true
var _update := ""
var _prompt := ""
var _action := ""
var _changed_at := -1
var _reply_max_lines := MAX_LINES
var _ink := MUTED


static func format_age(ms: int) -> String:
	var minutes := floori(maxi(ms, 0) / 60000.0)
	if minutes < 1:
		return "just now"
	if minutes < 60:
		return "%dm ago" % minutes
	if minutes < 1440:
		return "%dh ago" % floori(minutes / 60.0)
	return "%dd ago" % floori(minutes / 1440.0)


static func prompt_block_height(line_count: int) -> float:
	return 0.0 if line_count <= 0 else line_count * PROMPT_STEP + PROMPT_GAP


func show_agent(agent: Dictionary, stale: bool, now_ms := -1) -> void:
	var notice := ""
	var next_age := ""
	_offline = true
	if agent.is_empty():
		_fallback = "Vacant"
	elif stale:
		_fallback = "Reconnecting"
	elif agent.get("freshness", "live") != "live":
		_fallback = "Away"
	else:
		_offline = false
		var state := str(agent.get("attention", ""))
		if agent.get("pendingPrompt", false):
			notice = "Approval pending"
		elif agent.get("needsYou", false) or state == "blocked":
			notice = "Needs input"
		elif state == "failed":
			notice = "Failed"
		elif state == "done" and agent.get("finish") and not agent.get("finishSeen", false):
			notice = "Finished"
		# A plan step is current work only while the agent is on it.
		_fallback = _current_step(agent.get("plan")) if state in ["working", "blocked"] else ""
		var raw_changed: Variant = agent.get("changedAt")
		var changed_ms := -1
		if raw_changed is int:
			var raw_int: int = raw_changed
			if raw_int > 0:
				changed_ms = raw_int
		elif raw_changed is float:
			var raw_float: float = raw_changed
			if is_finite(raw_float) and raw_float > 0.0 and raw_float < 1e16:
				changed_ms = roundi(raw_float)
		if changed_ms > 0:
			_changed_at = changed_ms
			var now := now_ms if now_ms >= 0 else roundi(Time.get_unix_time_from_system() * 1000.0)
			next_age = format_age(now - _changed_at)
		else:
			_changed_at = -1
	if _offline:
		_update = ""
		_prompt = ""
		_action = ""
		_changed_at = -1
	_apply(notice, next_age)


func refresh_age(now_ms := -1) -> void:
	if _offline or _changed_at <= 0:
		return
	var now := now_ms if now_ms >= 0 else roundi(Time.get_unix_time_from_system() * 1000.0)
	_apply(alert, format_age(now - _changed_at))


## An empty refresh can clear the action without replacing the last reply or prompt.
func show_preview(update: Variant, action: Variant, keep_reply := false, user_prompt: Variant = null) -> void:
	if _offline:
		return
	var reply := _clean_text(update)
	if reply or not keep_reply:
		_update = reply
	if user_prompt != null:
		_prompt = _clean_text(user_prompt, MAX_PROMPT_CHARS)
	elif not keep_reply:
		_prompt = ""
	_action = clean_action(action)
	_apply(alert, age)


static func clean_action(action: Variant) -> String:
	return str(action) if action is String and (_command.search(str(action)) or _tool.search(str(action))) else ""


static func text_font() -> Font:
	if not _sans:
		var bold := FontVariation.new()
		bold.base_font = ThemeDB.fallback_font
		bold.variation_embolden = 0.4
		_sans = bold
	return _sans


func _apply(notice: String, next_age: String) -> void:
	var next := _update if not _update.is_empty() else _fallback
	var ink := MUTED if _offline else INK_SOFT if _update.is_empty() else INK
	var prompt_changed := _prompt != prompt
	var next_prompt_lines := prompt_lines
	if prompt_changed:
		next_prompt_lines = PackedStringArray() if _prompt.is_empty() else _wrap_lines(text_font(), "› " + _prompt, TEXT_WIDTH, PROMPT_SIZE, PROMPT_MAX_LINES)
	var next_reply_max := MAX_LINES if next_prompt_lines.is_empty() else floori((BODY_HEIGHT - prompt_block_height(next_prompt_lines.size())) / LINE_STEP)
	if notice == alert and next_age == age and not prompt_changed and next == text and _action == command and ink == _ink and next_reply_max == _reply_max_lines:
		return
	alert = notice
	age = next_age
	prompt = _prompt
	prompt_lines = next_prompt_lines
	command = _action
	_ink = ink
	if next != text or next_reply_max != _reply_max_lines:
		text = next
		_reply_max_lines = next_reply_max
		lines = _wrap_lines(text_font(), text, TEXT_WIDTH, MAIN_SIZE, _reply_max_lines)
	_repaint()


static func _clean_text(value: Variant, max_chars := MAX_TEXT_CHARS) -> String:
	if not value is String:
		return ""
	var result := _ansi.sub(str(value), "", true)
	result = _ws.sub(result, " ", true).strip_edges()
	if result.length() > max_chars:
		result = result.left(max_chars).strip_edges()
	return result


static func _current_step(value: Variant) -> String:
	if not value is Dictionary:
		return ""
	var plan: Dictionary = value
	return _clean_text(plan.get("current", ""), MAX_SNIPPET_CHARS)


static func _mono_font() -> Font:
	if _mono:
		return _mono
	var loaded: FontFile = null
	if not OS.has_feature("editor"):
		loaded = load(TerminalView.FONT_PATH) as FontFile
	else:
		loaded = FontFile.new()
		if loaded.load_dynamic_font(TerminalView.FONT_PATH) != OK:
			loaded = null
	if loaded:
		loaded.multichannel_signed_distance_field = true
		loaded.generate_mipmaps = true
		_mono = loaded
	else:
		_mono = ThemeDB.fallback_font
	return _mono


func _repaint() -> void:
	queue_redraw()
	var view := get_parent() as SubViewport
	if view:
		view.render_target_update_mode = SubViewport.UPDATE_ONCE


static func _fit_text(font: Font, value: String, width: float, size: int) -> String:
	if font.get_string_size(value, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x <= width:
		return value
	var lo := 0
	var hi := value.length()
	while lo < hi:
		var mid := ceili((lo + hi) / 2.0)
		if font.get_string_size(value.left(mid).strip_edges() + "…", HORIZONTAL_ALIGNMENT_LEFT, -1, size).x <= width:
			lo = mid
		else:
			hi = mid - 1
	var cut := value.left(lo)
	var boundary := cut.rfind(" ")
	if boundary > floori(lo / 2.0):
		cut = cut.left(boundary)
	return cut.strip_edges() + "…" if lo > 0 else "…"


# Wrap at words; the last line ends in an ellipsis rather than shrinking.
static func _wrap_lines(font: Font, value: String, width: float, size: int, max_lines: int) -> PackedStringArray:
	var result := PackedStringArray()
	var remaining := value.strip_edges()
	while not remaining.is_empty() and result.size() < max_lines:
		if font.get_string_size(remaining, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x <= width:
			result.append(remaining)
			break
		if result.size() == max_lines - 1:
			result.append(_fit_text(font, remaining, width, size))
			break
		var words := remaining.split(" ")
		var line := ""
		var used := 0
		for word in words:
			var candidate := word if line.is_empty() else line + " " + word
			if font.get_string_size(candidate, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x > width:
				break
			line = candidate
			used += 1
		if used == 0:
			var lo := 1
			var hi := remaining.length()
			while lo < hi:
				var mid := ceili((lo + hi) / 2.0)
				if font.get_string_size(remaining.left(mid), HORIZONTAL_ALIGNMENT_LEFT, -1, size).x <= width:
					lo = mid
				else:
					hi = mid - 1
			result.append(remaining.left(lo))
			remaining = remaining.substr(lo).strip_edges()
		else:
			result.append(line)
			remaining = " ".join(words.slice(used)).strip_edges()
	return result


func body_top() -> float:
	# Reserve the entire reply area even when either live band is empty.
	var height := lines.size() * LINE_STEP if _offline else BODY_HEIGHT
	return (1080.0 - height) / 2.0


func reply_top() -> float:
	return body_top() + prompt_block_height(prompt_lines.size())


func _draw() -> void:
	draw_rect(Rect2(0, 0, 1920, 1080), PAPER)
	var sans := text_font()
	var top := body_top()
	if alert:
		draw_string(sans, Vector2(MARGIN, top - BAND + ALERT_BASELINE), alert, HORIZONTAL_ALIGNMENT_LEFT, TEXT_WIDTH, ALERT_SIZE,
			GOLD if alert == "Finished" else AMBER)
	if age:
		draw_string(sans, Vector2(MARGIN, top - BAND + ALERT_BASELINE), age, HORIZONTAL_ALIGNMENT_RIGHT, TEXT_WIDTH, AGE_SIZE, MUTED)
	if not prompt_lines.is_empty():
		var py := top + PROMPT_BASELINE
		for pline in prompt_lines:
			draw_string(sans, Vector2(MARGIN, py), pline, HORIZONTAL_ALIGNMENT_LEFT, TEXT_WIDTH, PROMPT_SIZE, MUTED)
			py += PROMPT_STEP
		var divider_y := top + prompt_lines.size() * PROMPT_STEP + 12.0
		draw_line(Vector2(MARGIN, divider_y), Vector2(MARGIN + TEXT_WIDTH, divider_y), DIVIDER, 2.0)
	var y := reply_top() + MAIN_BASELINE
	for line in lines:
		draw_string(sans, Vector2(MARGIN, y), line, HORIZONTAL_ALIGNMENT_LEFT, TEXT_WIDTH, MAIN_SIZE, _ink)
		y += LINE_STEP
	if command:
		var label := command if _tool.search(command) else "$ " + command
		draw_string(_mono_font(), Vector2(MARGIN, top + BODY_HEIGHT + COMMAND_BASELINE), label,
			HORIZONTAL_ALIGNMENT_LEFT, TEXT_WIDTH, COMMAND_SIZE, MINT)
