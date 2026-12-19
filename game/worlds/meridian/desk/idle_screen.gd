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

var _display_name := "Vacant"
var _changed_at := 0


func display(title: String, source: String, detail: String) -> void:
	if project == title and machine == source and address == detail:
		return
	project = title
	machine = source
	address = detail
	_repaint()


func show_agent(agent: Dictionary, helpers: int, stale: bool) -> void:
	var label := "Vacant" if agent.is_empty() else Board.agent_label(agent, stale)
	var title := label.to_upper()
	var state := str(agent.get("attention", "unknown"))
	var notice := ""
	var note := ""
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
	refresh_age(roundi(Time.get_unix_time_from_system() * 1000))
	if agent_name == title and _display_name == label and status == state \
			and alert == notice and active == helpers and snippet == note:
		return
	agent_name = title
	_display_name = label
	status = state
	alert = notice
	active = helpers
	snippet = note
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


func _dot_color() -> Color:
	if alert in ["APPROVAL PENDING", "NEEDS INPUT"] or status in ["BLOCKED", "FAILED"]:
		return AMBER
	if status == "WORKING":
		return Board.MINT
	if alert == "FINISHED" or status == "DONE":
		return Board.GOLD
	return INK_MUTED


func _status_color(offline: bool) -> Color:
	if offline:
		return INK_MUTED
	if alert in ["APPROVAL PENDING", "NEEDS INPUT"] or status in ["BLOCKED", "FAILED"]:
		return AMBER
	if status == "WORKING":
		return Board.MINT
	if alert == "FINISHED" or status == "DONE":
		return Board.GOLD
	return INK_SOFT


func _subtitle() -> String:
	if status == "RECONNECTING":
		return "Waiting for companion link"
	if status == "AWAY":
		return "Session away"
	if active > 0:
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
	if boundary > lo / 2:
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
	# Top bar: status indicator dot, clean agent name, quiet desk address + elapsed age.
	draw_circle(Vector2(152, 144), 14.0, _dot_color(), true, -1.0, true)
	_line(_display_name, 196, 164, 1040, 62, INK_SOFT if offline else INK, HORIZONTAL_ALIGNMENT_LEFT, sans)
	var meta := "%s · %s" % [place, age] if not age.is_empty() else place
	_line(meta, 1260, 158, 524, 38, INK_MUTED, HORIZONTAL_ALIGNMENT_RIGHT, mono)
	draw_line(Vector2(136, 228), Vector2(1784, 228), RULE, 2.0)

	# Center body: calm status label paired with up to 2 wrapped snippet lines or subtle subtitle.
	var has_snippet := not snippet.is_empty()
	var subtitle := "" if has_snippet else _subtitle()
	var status_y := 454.0 if (has_snippet or not subtitle.is_empty()) else 556.0
	_line(_status_label(), 136, status_y, 1648, 84, _status_color(offline), HORIZONTAL_ALIGNMENT_LEFT, sans)
	if has_snippet:
		var lines := _wrap_lines(mono, snippet, 1648.0, 46, 2)
		for i in lines.size():
			_line(lines[i], 136, 558.0 + i * 74.0, 1648, 46, INK_SOFT, HORIZONTAL_ALIGNMENT_LEFT, mono)
	elif not subtitle.is_empty():
		_line(subtitle, 136, 554, 1648, 44, INK_MUTED, HORIZONTAL_ALIGNMENT_LEFT, sans)

	# Bottom subtle footer: muted workspace name left, machine name + active helper pill right.
	draw_line(Vector2(136, 852), Vector2(1784, 852), RULE, 2.0)
	_line(project, 136, 954, 920, 38, INK_MUTED, HORIZONTAL_ALIGNMENT_LEFT, sans)
	if not offline and active > 0:
		var pill_text := "%d %s" % [active, "helper" if active == 1 else "helpers"]
		var text_w := mono.get_string_size(pill_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 32).x
		var pill_w := text_w + 48.0
		var pill_rect := Rect2(1784.0 - pill_w, 912.0, pill_w, 58.0)
		draw_rect(pill_rect, PILL_BG, true)
		draw_rect(pill_rect, Color(Board.MINT, 0.38), false, 2.0)
		_line(pill_text, pill_rect.position.x, 952, pill_w, 32, Board.MINT, HORIZONTAL_ALIGNMENT_CENTER, mono)
		var machine_right := pill_rect.position.x - 34.0
		var machine_width := maxf(80.0, machine_right - 1080.0)
		_line(machine, machine_right - machine_width, 954, machine_width, 38, INK_MUTED, HORIZONTAL_ALIGNMENT_RIGHT, sans)
	else:
		_line(machine, 1080, 954, 704, 38, INK_MUTED, HORIZONTAL_ALIGNMENT_RIGHT, sans)
