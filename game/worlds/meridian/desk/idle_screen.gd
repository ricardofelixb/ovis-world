extends Node2D

const Board = preload("res://core/presentation/operations_board.gd")
const TerminalView = preload("res://core/terminal/terminal_view.gd")

const PAPER := TerminalView.PAPER
const INK := TerminalView.INK
const INK_SOFT := Color("a9bac6")
const INK_MUTED := Color("6c8090")
const FRAME := Color("243442")
const RULE := Color("1c2a36")
const PILL_BG := Color("15222c")
const AMBER := Color("ffad51")
const MAX_SNIPPET_CHARS := 160
const MAX_MODEL_CHARS := 32
const MAX_HELPER_ROWS := 3

static var _ansi := RegEx.create_from_string(r"\x1b(?:\[[0-?]*[ -/]*[@-~]|\][^\x07\x1b]*(?:\x07|\x1b\\))")
static var _ws := RegEx.create_from_string(r"[\s\p{Cc}\p{Cf}\p{Zl}\p{Zp}]+")
static var _mono: Font

var project := "Vacant"
var machine := ""
var address := "Meridian"
var agent_name := "VACANT"
var status := ""
var alert := ""
var age := ""
var active := 0
var snippet := ""
var plan := {}
var context_percent := -1
var model_label := ""
var background_tasks := 0
var helper_summaries: Array[Dictionary] = []

var _display_name := "Vacant"
var _changed_at := 0


func display(title: String, source: String, detail: String) -> void:
	if project == title and machine == source and address == detail:
		return
	project = title
	machine = source
	address = detail
	_repaint()


func show_agent(agent: Dictionary, helpers: int, stale: bool, helper_rows: Array[Dictionary] = []) -> void:
	var label := "Vacant" if agent.is_empty() else Board.agent_label(agent, stale)
	var title := label.to_upper()
	var state := str(agent.get("attention", "unknown"))
	var notice := ""
	var note := ""
	var next_plan := {}
	var next_context := -1
	var next_model := ""
	var next_bg := 0
	var next_helpers: Array[Dictionary] = []
	_changed_at = 0
	if agent.is_empty():
		state = ""
		helpers = 0
	elif stale or agent.get("freshness", "live") != "live":
		state = "RECONNECTING" if stale else "AWAY"
		helpers = 0
	else:
		if agent.get("pendingPrompt", false):
			notice = "APPROVAL PENDING"
		elif agent.get("needsYou", false) or state == "blocked":
			notice = "NEEDS INPUT"
		elif not Board._helper(agent) and state == "done" and not agent.get("finishSeen", false):
			notice = "FINISHED"
		# The clock dates the reported status, never the separate approval notice.
		if state not in ["working", "blocked", "waiting", "idle", "done", "failed"]:
			state = "unknown"
		elif agent.get("changedAt") is int or agent.get("changedAt") is float:
			_changed_at = agent.changedAt
		state = state.to_upper()
		note = _clean_snippet(agent.get("snippet", ""))
		next_plan = _clean_plan(agent.get("plan"))
		next_context = _clean_context_percent(agent.get("contextPercent"))
		next_model = _clean_model_label(agent.get("modelLabel", ""))
		next_bg = _clean_background_tasks(agent.get("backgroundTasks"))
		next_helpers = _normalize_helpers(helper_rows)
	refresh_age(roundi(Time.get_unix_time_from_system() * 1000))
	if agent_name == title and _display_name == label and status == state \
			and alert == notice and active == helpers and snippet == note \
			and plan == next_plan and context_percent == next_context \
			and model_label == next_model and background_tasks == next_bg \
			and helper_summaries == next_helpers:
		return
	agent_name = title
	_display_name = label
	status = state
	alert = notice
	active = helpers
	snippet = note
	plan = next_plan
	context_percent = next_context
	model_label = next_model
	background_tasks = next_bg
	helper_summaries = next_helpers
	_repaint()


func refresh_age(now: int) -> void:
	var elapsed := ""
	# Ignore unset, seconds-scale and future timestamps.
	if _changed_at >= 1_000_000_000_000 and _changed_at <= now:
		var minutes := floori((now - _changed_at) / 60000.0)
		if minutes >= 1440:
			elapsed = "%dd %dh" % [floori(minutes / 1440.0), floori(minutes / 60.0) % 24]
		elif minutes >= 60:
			elapsed = "%dh %02dm" % [floori(minutes / 60.0), minutes % 60]
		else:
			elapsed = "%dm" % minutes if minutes else "<1m"
	if age != elapsed:
		age = elapsed
		_repaint()


static func _clean_snippet(value: Variant) -> String:
	if not value is String:
		return ""
	var text := _ansi.sub(str(value), "", true)
	text = _ws.sub(text, " ", true).strip_edges()
	if text.length() > MAX_SNIPPET_CHARS:
		text = text.left(MAX_SNIPPET_CHARS).strip_edges()
	return text


static func _clean_model_label(value: Variant) -> String:
	var text := _clean_snippet(value)
	if text.length() > MAX_MODEL_CHARS:
		text = text.left(MAX_MODEL_CHARS).strip_edges()
	return text


static func _clean_int(value: Variant) -> int:
	if value is int:
		return value
	if value is float:
		var num: float = value
		if is_finite(num) and num == floor(num):
			return int(num)
	return -1


static func _clean_plan(value: Variant) -> Dictionary:
	if not value is Dictionary:
		return {}
	var raw: Dictionary = value
	var done := _clean_int(raw.get("done"))
	var total := _clean_int(raw.get("total"))
	if total <= 0 or done < 0 or done > total:
		return {}
	var current := _clean_snippet(raw.get("current", ""))
	var result := {"done": done, "total": total}
	if not current.is_empty():
		result["current"] = current
	return result


static func _clean_context_percent(value: Variant) -> int:
	if value is int:
		var n: int = value
		return n if n >= 0 and n <= 100 else -1
	if value is float:
		var num: float = value
		if is_finite(num) and num >= 0.0 and num <= 100.0:
			return clampi(roundi(num), 0, 100)
	return -1


static func _clean_background_tasks(value: Variant) -> int:
	var count := _clean_int(value)
	return count if count > 0 else 0


static func _clean_role(value: Variant) -> String:
	if not value is String:
		return ""
	var role := str(value)
	return role if role in ["implement", "review", "explore"] else ""


static func _normalize_helpers(rows: Array[Dictionary]) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for helper in rows:
		if helper.is_empty() or helper.get("freshness", "live") != "live":
			continue
		var raw_state := str(helper.get("attention", "unknown"))
		var pending: bool = helper.get("pendingPrompt", false) == true
		var needs: bool = helper.get("needsYou", false) == true
		var priority := 3
		var word := "Unknown"
		var tone := "muted"
		if pending:
			priority = 0
			word = "Approval"
			tone = "amber"
		elif needs or raw_state == "blocked":
			priority = 0
			word = "Needs input"
			tone = "amber"
		elif raw_state == "failed":
			priority = 0
			word = "Failed"
			tone = "amber"
		elif raw_state == "working":
			priority = 1
			word = "Working"
			tone = "mint"
		elif raw_state == "waiting":
			priority = 2
			word = "Waiting"
			tone = "muted"
		elif raw_state == "done":
			priority = 2
			word = "Finished"
			tone = "gold"
		elif raw_state == "idle":
			priority = 3
			word = "Idle"
			tone = "muted"
		var note := _clean_snippet(helper.get("snippet", ""))
		if note.is_empty():
			var h_plan := _clean_plan(helper.get("plan"))
			note = str(h_plan.get("current", ""))
		result.append({
			"key": str(helper.get("key", "")),
			"label": Board.agent_label(helper, false),
			"role": _clean_role(helper.get("agentRole", "")),
			"status": word,
			"tone": tone,
			"priority": priority,
			"snippet": note,
		})
	result.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var pa: int = a.priority
		var pb: int = b.priority
		if pa != pb:
			return pa < pb
		var la := str(a.label).to_lower()
		var lb := str(b.label).to_lower()
		if la != lb:
			return la < lb
		return str(a.key) < str(b.key)
	)
	return result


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
	(get_parent() as SubViewport).render_target_update_mode = SubViewport.UPDATE_ONCE


func _status_label() -> String:
	if alert == "APPROVAL PENDING":
		return "Approval pending"
	if alert == "NEEDS INPUT":
		return "Needs input"
	if alert == "FINISHED":
		return "Finished"
	match status:
		"WORKING": return "Working"
		"BLOCKED": return "Needs input"
		"WAITING": return "Waiting"
		"FAILED": return "Failed"
		"DONE": return "Finished"
		"IDLE": return "Idle"
		"RECONNECTING": return "Reconnecting"
		"AWAY": return "Away"
		"UNKNOWN": return "Unknown"
	return "Idle"


func _accent_color(fallback: Color) -> Color:
	if alert in ["APPROVAL PENDING", "NEEDS INPUT"] or status in ["BLOCKED", "FAILED"]:
		return AMBER
	if status == "WORKING":
		return Board.MINT
	if alert == "FINISHED" or status == "DONE":
		return Board.GOLD
	return fallback


func _tone_color(tone: String) -> Color:
	match tone:
		"amber": return AMBER
		"mint": return Board.MINT
		"gold": return Board.GOLD
	return INK_MUTED


func _body_snippet() -> String:
	if plan.is_empty():
		return snippet
	var done_count: int = plan.done
	var total_count: int = plan.total
	var current_step := str(plan.get("current", ""))
	if snippet.is_empty():
		return current_step
	var count_only := "%d/%d %s" % [done_count, total_count, "step" if total_count == 1 else "steps"]
	if snippet == count_only:
		return current_step
	var prefix := "%d/%d · " % [done_count, total_count]
	if snippet.begins_with(prefix):
		return snippet.substr(prefix.length()).strip_edges()
	return snippet


func _subtitle() -> String:
	if status == "RECONNECTING":
		return "Waiting for companion link"
	if status == "AWAY":
		return "Session away"
	if active > 0 and helper_summaries.is_empty():
		return "%d active %s" % [active, "helper" if active == 1 else "helpers"]
	if alert == "APPROVAL PENDING":
		return "Waiting for your approval"
	if alert == "NEEDS INPUT":
		return "Waiting for your reply"
	return ""


func _fit_text(font: Font, text: String, width: float, size: int) -> String:
	if font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x <= width:
		return text
	var lo := 0
	var hi := text.length()
	while lo < hi:
		var mid := ceili((lo + hi) / 2.0)
		if font.get_string_size(text.left(mid).strip_edges() + "…", HORIZONTAL_ALIGNMENT_LEFT, -1, size).x <= width:
			lo = mid
		else:
			hi = mid - 1
	var cut := text.left(lo)
	var boundary := cut.rfind(" ")
	if boundary > floori(lo / 2.0):
		cut = cut.left(boundary)
	return cut.strip_edges() + "…" if lo > 0 else "…"


func _wrap_lines(font: Font, text: String, width: float, size: int, max_lines: int) -> PackedStringArray:
	var result := PackedStringArray()
	var remaining := text.strip_edges()
	while not remaining.is_empty() and result.size() < max_lines:
		if result.size() == max_lines - 1:
			result.append(_fit_text(font, remaining, width, size))
			break
		if font.get_string_size(remaining, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x <= width:
			result.append(remaining)
			break
		var words := remaining.split(" ")
		var line := ""
		var used := 0
		for word in words:
			var candidate := word if line.is_empty() else line + " " + word
			if font.get_string_size(candidate, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x <= width:
				line = candidate
				used += 1
			else:
				break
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


func _line(text: String, x: float, baseline: float, width: float, size: int, color: Color,
		align := HORIZONTAL_ALIGNMENT_LEFT, font: Font = null) -> void:
	if text.is_empty():
		return
	var face := font if font else ThemeDB.fallback_font
	var measured := face.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
	var fit := mini(size, floori(size * width / maxf(1.0, measured)))
	draw_string(face, Vector2(x, baseline), text, align, width, fit, color)


func _top_bar_title_width(mono: Font, meta: String, has_telemetry: bool) -> float:
	if has_telemetry:
		var meta_w := minf(744.0, mono.get_string_size(meta, HORIZONTAL_ALIGNMENT_LEFT, -1, 34).x)
		var tel_w := 0.0
		if context_percent >= 0:
			var ctx_text := "%s · %d%% ctx" % [model_label, context_percent] if not model_label.is_empty() else "%d%% ctx" % context_percent
			tel_w = minf(608.0, mono.get_string_size(ctx_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 30).x) + 136.0
		else:
			tel_w = minf(744.0, mono.get_string_size(model_label, HORIZONTAL_ALIGNMENT_LEFT, -1, 30).x)
		var right_w := minf(744.0, maxf(meta_w, tel_w))
		return clampf(1784.0 - right_w - 48.0 - 196.0, 820.0, 1220.0)
	var meta_width := minf(524.0, mono.get_string_size(meta, HORIZONTAL_ALIGNMENT_LEFT, -1, 38).x)
	return clampf(1784.0 - meta_width - 48.0 - 196.0, 1040.0, 1340.0)


func _draw_top_bar(sans: Font, mono: Font, place: String, offline: bool) -> void:
	var has_telemetry := not offline and (not model_label.is_empty() or context_percent >= 0)
	var meta := "%s · %s" % [place, age] if not age.is_empty() else place
	draw_circle(Vector2(152, 144), 14.0, INK_MUTED if offline else _accent_color(INK_MUTED), true, -1.0, true)
	_line(_display_name, 196, 164, _top_bar_title_width(mono, meta, has_telemetry), 62, INK_SOFT if offline else INK, HORIZONTAL_ALIGNMENT_LEFT, sans)
	if has_telemetry:
		_line(meta, 1040, 124, 744, 34, INK_MUTED, HORIZONTAL_ALIGNMENT_RIGHT, mono)
		if context_percent >= 0:
			var bar_rect := Rect2(1668.0, 166.0, 116.0, 10.0)
			draw_rect(bar_rect, RULE, true)
			var fill_w := roundf(bar_rect.size.x * clampf(float(context_percent) / 100.0, 0.0, 1.0))
			if fill_w > 0.0:
				var ctx_color := AMBER if context_percent >= 85 else (Board.GOLD if context_percent >= 70 else Color(Board.MINT, 0.85))
				draw_rect(Rect2(bar_rect.position, Vector2(fill_w, bar_rect.size.y)), ctx_color, true)
			var ctx_text := "%s · %d%% ctx" % [model_label, context_percent] if not model_label.is_empty() else "%d%% ctx" % context_percent
			_line(ctx_text, 1040, 180, 608, 30, INK_SOFT, HORIZONTAL_ALIGNMENT_RIGHT, mono)
		else:
			_line(model_label, 1040, 180, 744, 30, INK_SOFT, HORIZONTAL_ALIGNMENT_RIGHT, mono)
	else:
		_line(meta, 1260, 158, 524, 38, INK_MUTED, HORIZONTAL_ALIGNMENT_RIGHT, mono)
	draw_line(Vector2(136, 228), Vector2(1784, 228), RULE, 2.0)


func _draw_helpers(sans: Font, mono: Font) -> void:
	draw_line(Vector2(136, 540), Vector2(1784, 540), RULE, 2.0)
	_line("HELPERS", 136, 592, 400, 26, INK_MUTED, HORIZONTAL_ALIGNMENT_LEFT, mono)
	if helper_summaries.size() > MAX_HELPER_ROWS:
		_line("+%d more" % (helper_summaries.size() - MAX_HELPER_ROWS), 1384, 592, 400, 26, INK_MUTED, HORIZONTAL_ALIGNMENT_RIGHT, mono)
	var visible_count := mini(MAX_HELPER_ROWS, helper_summaries.size())
	for i in visible_count:
		var row: Dictionary = helper_summaries[i]
		var baseline := 660.0 + i * 68.0
		var tone_color := _tone_color(str(row.get("tone", "muted")))
		draw_circle(Vector2(150, baseline - 12.0), 8.0, tone_color, true, -1.0, true)
		var cursor_x := 180.0
		var role_text := str(row.get("role", ""))
		if not role_text.is_empty():
			var role_w := mono.get_string_size(role_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 24).x + 28.0
			var role_rect := Rect2(cursor_x, baseline - 32.0, role_w, 42.0)
			draw_rect(role_rect, PILL_BG, true)
			draw_rect(role_rect, FRAME, false, 1.5)
			_line(role_text, role_rect.position.x, baseline - 4.0, role_w, 24, INK_SOFT, HORIZONTAL_ALIGNMENT_CENTER, mono)
			cursor_x += role_w + 22.0
		_line(str(row.get("status", "")), 1524, baseline, 260, 30, tone_color, HORIZONTAL_ALIGNMENT_RIGHT, mono)
		var avail := maxf(120.0, 1500.0 - cursor_x)
		var h_label := str(row.get("label", "Helper"))
		var h_snippet := str(row.get("snippet", ""))
		if h_snippet.is_empty():
			_line(_fit_text(sans, h_label, avail, 34), cursor_x, baseline, avail, 34, INK, HORIZONTAL_ALIGNMENT_LEFT, sans)
		else:
			var label_fit := _fit_text(sans, h_label, minf(avail * 0.50, 600.0), 34)
			var label_w := sans.get_string_size(label_fit, HORIZONTAL_ALIGNMENT_LEFT, -1, 34).x
			_line(label_fit, cursor_x, baseline, label_w + 8.0, 34, INK, HORIZONTAL_ALIGNMENT_LEFT, sans)
			var detail_x := cursor_x + label_w + 18.0
			var detail_w := maxf(0.0, 1500.0 - detail_x)
			if detail_w > 48.0:
				_line(_fit_text(mono, "· " + h_snippet, detail_w, 30), detail_x, baseline, detail_w, 30, INK_MUTED, HORIZONTAL_ALIGNMENT_LEFT, mono)


func _draw_footer(sans: Font, mono: Font, offline: bool) -> void:
	draw_line(Vector2(136, 852), Vector2(1784, 852), RULE, 2.0)
	var right_x := 1784.0
	var show_pill := not offline and active > 0 and (helper_summaries.is_empty() or helper_summaries.size() > MAX_HELPER_ROWS)
	if show_pill:
		var pill_text := "%d %s" % [active, "helper" if active == 1 else "helpers"]
		var text_w := mono.get_string_size(pill_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 32).x
		var pill_w := text_w + 48.0
		var pill_rect := Rect2(right_x - pill_w, 912.0, pill_w, 58.0)
		draw_rect(pill_rect, PILL_BG, true)
		draw_rect(pill_rect, Color(Board.MINT, 0.38), false, 2.0)
		_line(pill_text, pill_rect.position.x, 952, pill_w, 32, Board.MINT, HORIZONTAL_ALIGNMENT_CENTER, mono)
		right_x = pill_rect.position.x - 34.0
	if not machine.is_empty():
		var machine_w := minf(560.0, maxf(80.0, right_x - 820.0))
		var measured_m := sans.get_string_size(machine, HORIZONTAL_ALIGNMENT_LEFT, -1, 38).x
		var used_m := minf(machine_w, measured_m)
		_line(machine, right_x - machine_w, 954, machine_w, 38, INK_MUTED, HORIZONTAL_ALIGNMENT_RIGHT, sans)
		right_x -= used_m + 34.0
	if not offline and background_tasks > 0:
		var bg_text := "%d bg" % background_tasks
		var bg_w := mono.get_string_size(bg_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 30).x + 36.0
		var bg_rect := Rect2(right_x - bg_w, 916.0, bg_w, 50.0)
		draw_rect(bg_rect, PILL_BG, true)
		draw_rect(bg_rect, FRAME, false, 1.5)
		_line(bg_text, bg_rect.position.x, 951, bg_w, 30, INK_SOFT, HORIZONTAL_ALIGNMENT_CENTER, mono)
		right_x = bg_rect.position.x - 30.0
	_line(project, 136, 954, maxf(240.0, right_x - 160.0), 38, INK_MUTED, HORIZONTAL_ALIGNMENT_LEFT, sans)


func _draw() -> void:
	var sans := ThemeDB.fallback_font
	var mono := _mono_font()
	var place := address.replace(" / ", " · ")
	draw_rect(Rect2(0, 0, 1920, 1080), PAPER)
	draw_rect(Rect2(56, 52, 1808, 976), FRAME, false, 2.0)

	if status.is_empty():
		_line(place, 1260, 148, 524, 38, INK_MUTED, HORIZONTAL_ALIGNMENT_RIGHT, mono)
		_line("Vacant", 136, 536, 1648, 76, INK_SOFT.darkened(0.22), HORIZONTAL_ALIGNMENT_CENTER, sans)
		var room_meta := "%s · %s" % [project, machine] if not machine.is_empty() else (
			project if not project.is_empty() and project.to_lower() != "vacant" else ""
		)
		if not room_meta.is_empty():
			_line(room_meta, 136, 614, 1648, 38, INK_MUTED, HORIZONTAL_ALIGNMENT_CENTER, mono)
		return

	var offline := status in ["RECONNECTING", "AWAY"]
	_draw_top_bar(sans, mono, place, offline)

	# Center body: calm status label (with slim plan bar) + up to 2 wrapped snippet lines or subtle subtitle.
	var has_helpers := not offline and not helper_summaries.is_empty()
	var body_text := "" if offline else _body_snippet()
	var has_body := not body_text.is_empty()
	var subtitle := "" if has_body else _subtitle()
	var status_y := (338.0 if (has_body or not subtitle.is_empty()) else 402.0) if has_helpers \
		else (454.0 if (has_body or not subtitle.is_empty()) else 556.0)
	var status_size := 76 if has_helpers else 84
	var has_plan := not offline and not plan.is_empty()
	_line(_status_label(), 136, status_y, 1120 if has_plan else 1648, status_size,
		INK_MUTED if offline else _accent_color(INK_SOFT), HORIZONTAL_ALIGNMENT_LEFT, sans)
	if has_plan:
		var done_count: int = plan.done
		var total_count: int = plan.total
		var plan_bar := Rect2(1544.0, status_y - 26.0, 240.0, 12.0)
		draw_rect(plan_bar, RULE, true)
		var plan_fill := roundf(plan_bar.size.x * clampf(float(done_count) / float(total_count), 0.0, 1.0))
		if plan_fill > 0.0:
			var plan_color := Board.GOLD if done_count >= total_count else Board.MINT
			draw_rect(Rect2(plan_bar.position, Vector2(plan_fill, plan_bar.size.y)), plan_color, true)
		_line("%d/%d" % [done_count, total_count], 1300, status_y - 8.0, 222, 36, INK_SOFT, HORIZONTAL_ALIGNMENT_RIGHT, mono)
	if has_body:
		var body_size := 40 if has_helpers else 46
		var body_base := 420.0 if has_helpers else 558.0
		var body_step := 60.0 if has_helpers else 74.0
		var lines := _wrap_lines(mono, body_text, 1648.0, body_size, 2)
		for i in lines.size():
			_line(lines[i], 136, body_base + i * body_step, 1648, body_size, INK_SOFT, HORIZONTAL_ALIGNMENT_LEFT, mono)
	elif not subtitle.is_empty():
		_line(subtitle, 136, 420.0 if has_helpers else 554.0, 1648, 38 if has_helpers else 44, INK_MUTED, HORIZONTAL_ALIGNMENT_LEFT, sans)

	if has_helpers:
		_draw_helpers(sans, mono)
	_draw_footer(sans, mono, offline)
