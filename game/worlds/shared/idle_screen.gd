extends Node2D

## Borderless walking-distance preview on terminal paper. The desk already
## names the pane and shows state, so the glass carries an actionable alert
## and relative age tag, a dimmed latest user prompt, the agent's latest
## short update and one recognizable command. Mid-turn, it carries the current
## request, the agent's note on it, its last steps and the time spent instead.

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
## Working layout: the request in the main size, then the note, with the steps
## anchored to the bottom so the current one never moves.
const REQUEST_MAX_LINES := 3
## Until the agent says something, the request fills the glass.
const SOLO_SIZE := 88
const SOLO_STEP := 112.0
const SOLO_BASELINE := 82.0
const NOTE_SIZE := 52
const NOTE_STEP := 68.0
const NOTE_BASELINE := 50.0
const NOTE_GAP := 36.0
const STEP_SIZE := 52
const STEP_STEP := 70.0
const STEP_BOTTOM := 984.0
const STEP_INDENT := 48.0
const MAX_STEPS := 3
const MAX_STEP_CHARS := 80
const BODY_HEIGHT := MAX_LINES * LINE_STEP

static var _ansi := RegEx.create_from_string(r"\x1b(?:\[[0-?]*[ -/]*[@-~]|\][^\x07\x1b]*(?:\x07|\x1b\\))")
static var _ws := RegEx.create_from_string(r"[\s\p{Cc}\p{Cf}\p{Zl}\p{Zp}]+")
# Only shell prefixes get a prompt. Tool labels from companion/src/hc/steps.ts never carry arguments.
const TOOL_ACTIONS := ["Read file", "Edit file", "Search files", "Web search", "Read web page", "Update plan", "Use a helper",
	"Running tests", "Checking CI", "Building", "Installing dependencies", "Checking the code", "Reviewing changes",
	"Committing changes", "Working in git", "Checking GitHub", "Searching the code", "Making a web request",
	"Running a script", "Running a command"]
static var _tool := RegEx.create_from_string(r"^(?:1 tool call|1 command|(?:[2-9]|[1-9][0-9]{1,3}) (?:tool calls|commands))\z")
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
var working := false
var steps := PackedStringArray()

var _fallback := "Vacant"
var _offline := true
var _update := ""
var _prompt := ""
var _action := ""
var _notice := ""
var _mid_turn := false
var _work := {}
var _now := 0
var _changed_at := -1
var _ink := MUTED
var _shown := []


static func format_age(ms: int) -> String:
	var minutes := floori(maxi(ms, 0) / 60000.0)
	if minutes < 1:
		return "just now"
	if minutes < 60:
		return "%dm ago" % minutes
	if minutes < 1440:
		return "%dh ago" % floori(minutes / 60.0)
	return "%dd ago" % floori(minutes / 1440.0)


static func format_elapsed(ms: int) -> String:
	var minutes := floori(maxi(ms, 0) / 60000.0)
	if minutes < 1:
		return "just started"
	if minutes < 60:
		return "%dm" % minutes
	return "%dh %dm" % [floori(minutes / 60.0), minutes % 60]


static func _millis(value: Variant) -> int:
	if value is int:
		var whole: int = value
		return whole if whole > 0 else -1
	if value is float:
		var number: float = value
		if is_finite(number) and number > 0.0 and number < 1e16:
			return roundi(number)
	return -1


static func prompt_block_height(line_count: int) -> float:
	return 0.0 if line_count <= 0 else line_count * PROMPT_STEP + PROMPT_GAP


func show_agent(agent: Dictionary, stale: bool, now_ms := -1, defer_apply := false) -> void:
	_notice = ""
	_offline = true
	_mid_turn = false
	_changed_at = -1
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
			_notice = "Approval pending"
		elif agent.get("needsYou", false) or state == "blocked":
			_notice = "Needs input"
		elif state == "failed":
			_notice = "Failed"
		elif state == "done" and agent.get("finish") and not agent.get("finishSeen", false):
			_notice = "Finished"
		_mid_turn = state in ["working", "blocked"]
		# A plan step is current work only while the agent is on it.
		_fallback = _current_step(agent.get("plan")) if _mid_turn else ""
		if agent.get("resting") == true:
			_fallback = "Sleeping"
		_changed_at = _millis(agent.get("changedAt"))
	if _offline:
		_update = ""
		_prompt = ""
		_action = ""
		_work = {}
	if defer_apply and not _offline:
		_now = now_ms if now_ms >= 0 else roundi(Time.get_unix_time_from_system() * 1000.0)
		return
	_apply(now_ms)


func refresh_age(now_ms := -1) -> void:
	if not _offline:
		_apply(now_ms)


## An empty refresh can clear the action without replacing the last reply, prompt or work.
func show_preview(update: Variant, action: Variant, keep_reply := false, user_prompt: Variant = null, work := {}) -> void:
	if _offline:
		return
	var reply := _clean_text(update)
	if reply or not keep_reply:
		_update = reply
	if user_prompt != null:
		_prompt = _clean_text(user_prompt, MAX_PROMPT_CHARS)
	elif not keep_reply:
		_prompt = ""
	if not keep_reply:
		_work = work
	_action = clean_action(action)
	_apply(_now)


static func clean_action(action: Variant) -> String:
	return str(action) if action is String and (action in TOOL_ACTIONS or _command.search(str(action)) or _tool.search(str(action))) else ""


static func text_font() -> Font:
	if not _sans:
		var bold := FontVariation.new()
		bold.base_font = ThemeDB.fallback_font
		bold.variation_embolden = 0.4
		_sans = bold
	return _sans


func _apply(now_ms: int) -> void:
	_now = now_ms if now_ms >= 0 else roundi(Time.get_unix_time_from_system() * 1000.0)
	var on_turn := _mid_turn and not _work.is_empty()
	var next_steps := _clean_steps(_work.get("steps")) if on_turn else PackedStringArray()
	var next_alert := "Working" if on_turn and _notice.is_empty() else _notice
	var next_age := ""
	if on_turn and _notice.is_empty():
		var since := _millis(_work.get("since"))
		since = since if since > 0 else _changed_at
		next_age = format_elapsed(_now - since) if since > 0 else ""
	elif _changed_at > 0:
		next_age = format_age(_now - _changed_at)
	var next := _update if not _update.is_empty() else _fallback
	var ink := MUTED if _offline else INK_SOFT if on_turn or _update.is_empty() else INK
	var next_command := "" if on_turn else _action
	var shown := [on_turn, next_alert, next_age, _prompt, next, next_command, next_steps, ink]
	if shown == _shown:
		return
	_shown = shown
	working = on_turn
	alert = next_alert
	age = next_age
	prompt = _prompt
	text = next
	command = next_command
	steps = next_steps
	_ink = ink
	if working:
		var bottom := step_baseline(0) - STEP_STEP if steps else STEP_BOTTOM
		if text.is_empty():
			prompt_lines = _wrap_lines(text_font(), prompt, TEXT_WIDTH, SOLO_SIZE, floori((bottom - body_top()) / SOLO_STEP))
		else:
			prompt_lines = _wrap_lines(text_font(), prompt, TEXT_WIDTH, MAIN_SIZE, REQUEST_MAX_LINES)
		lines = _wrap_lines(text_font(), text, TEXT_WIDTH, NOTE_SIZE, floori((bottom - note_top()) / NOTE_STEP))
	else:
		prompt_lines = PackedStringArray() if prompt.is_empty() else _wrap_lines(text_font(), "› " + prompt, TEXT_WIDTH, PROMPT_SIZE, PROMPT_MAX_LINES)
		var room := MAX_LINES if prompt_lines.is_empty() else floori((BODY_HEIGHT - prompt_block_height(prompt_lines.size())) / LINE_STEP)
		lines = _wrap_lines(text_font(), text, TEXT_WIDTH, MAIN_SIZE, room)
	_repaint()


static func _clean_steps(value: Variant) -> PackedStringArray:
	var result := PackedStringArray()
	if value is Array:
		var entries: Array = value
		for entry: Variant in entries:
			var step := _clean_text(entry, MAX_STEP_CHARS)
			if step and result.size() < MAX_STEPS:
				result.append(step)
	return result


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


func note_top() -> float:
	return body_top() + (prompt_lines.size() * LINE_STEP + NOTE_GAP if prompt_lines else 0.0)


func step_baseline(index: int) -> float:
	return STEP_BOTTOM - (steps.size() - 1 - index) * STEP_STEP


func _draw_work(sans: Font) -> void:
	var solo := lines.is_empty()
	var y := body_top() + (SOLO_BASELINE if solo else MAIN_BASELINE)
	for line in prompt_lines:
		draw_string(sans, Vector2(MARGIN, y), line, HORIZONTAL_ALIGNMENT_LEFT, TEXT_WIDTH, SOLO_SIZE if solo else MAIN_SIZE, INK)
		y += SOLO_STEP if solo else LINE_STEP
	if prompt_lines and not solo:
		var rule := note_top() - NOTE_GAP / 2.0 + 4.0
		draw_line(Vector2(MARGIN, rule), Vector2(MARGIN + TEXT_WIDTH, rule), DIVIDER, 2.0)
	y = note_top() + NOTE_BASELINE
	for line in lines:
		draw_string(sans, Vector2(MARGIN, y), line, HORIZONTAL_ALIGNMENT_LEFT, TEXT_WIDTH, NOTE_SIZE, _ink)
		y += NOTE_STEP
	for i in steps.size():
		var current := i == steps.size() - 1
		var tone := MINT if current else MUTED
		y = step_baseline(i)
		draw_circle(Vector2(MARGIN + 12.0, y - 18.0), 12.0 if current else 7.0, tone)
		draw_string(sans, Vector2(MARGIN + STEP_INDENT, y), _fit_text(sans, steps[i], TEXT_WIDTH - STEP_INDENT, STEP_SIZE),
			HORIZONTAL_ALIGNMENT_LEFT, -1, STEP_SIZE, tone)


func _draw() -> void:
	draw_rect(Rect2(0, 0, 1920, 1080), PAPER)
	var sans := text_font()
	var top := body_top()
	if alert:
		draw_string(sans, Vector2(MARGIN, top - BAND + ALERT_BASELINE), alert, HORIZONTAL_ALIGNMENT_LEFT, TEXT_WIDTH, ALERT_SIZE,
			MINT if alert == "Working" else GOLD if alert == "Finished" else AMBER)
	if age:
		draw_string(sans, Vector2(MARGIN, top - BAND + ALERT_BASELINE), age, HORIZONTAL_ALIGNMENT_RIGHT, TEXT_WIDTH, AGE_SIZE, MUTED)
	if working:
		_draw_work(sans)
		return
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
		var label := "$ " + command if _command.search(command) else command
		draw_string(_mono_font(), Vector2(MARGIN, top + BODY_HEIGHT + COMMAND_BASELINE), label,
			HORIZONTAL_ALIGNMENT_LEFT, TEXT_WIDTH, COMMAND_SIZE, MINT)
