extends Node2D

const Board = preload("res://core/presentation/operations_board.gd")
const INK := Color("0b2026")
const RULE := Color("426469")
const AMBER := Color("ffad51")

var project := "Vacant"
var machine := ""
var address := "Meridian"
var agent_name := "VACANT"
var status := ""
var alert := ""
var age := ""
var active := 0
var _changed_at := 0


# Use display fields only. Reject paths and identity fallbacks before elision.
static func display_name(value: Variant, agent: Dictionary) -> String:
	if not value is String:
		return ""
	var text := str(value).strip_edges()
	if text.is_empty() or text != text.strip_escapes() or "/" in text or "\\" in text or ":" in text or "=" in text:
		return ""
	for field: String in ["key", "workspaceId", "machineId", "paneId", "terminalId"]:
		if text == agent.get(field):
			return ""
	return text


func display(title: String, source: String, detail: String) -> void:
	if project == title and machine == source and address == detail:
		return
	project = title
	machine = source
	address = detail
	_repaint()


func show_agent(agent: Dictionary, helpers: int, stale: bool) -> void:
	var label := display_name(agent.get("label"), agent)
	var title := Board.agent_label({
		"label": "" if label.to_lower() in ["terminal", "agent"] else label,
		"agentKind": display_name(agent.get("agentKind"), agent),
	})
	title = "VACANT" if agent.is_empty() else Board._elide(title, 18, "AGENT")
	var state := str(agent.get("attention", "unknown"))
	var notice := ""
	_changed_at = 0
	if agent.is_empty():
		state = ""
	elif stale or agent.get("freshness", "live") != "live":
		state = "RECONNECTING" if stale else "AWAY"
		helpers = 0
	else:
		if agent.get("pendingPrompt", false):
			notice = "APPROVAL PENDING"
		elif agent.get("needsYou", false) or state == "blocked":
			notice = "NEEDS INPUT"
		# The clock dates the reported status, never the separate approval notice.
		if state not in ["working", "blocked", "waiting", "idle", "done", "failed"]:
			state = "unknown"
		elif agent.get("changedAt") is int or agent.get("changedAt") is float:
			_changed_at = agent.changedAt
		state = state.to_upper()
	refresh_age(roundi(Time.get_unix_time_from_system() * 1000))
	if agent_name == title and status == state and alert == notice and active == helpers:
		return
	agent_name = title
	status = state
	alert = notice
	active = helpers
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


func _repaint() -> void:
	queue_redraw()
	(get_parent() as SubViewport).render_target_update_mode = SubViewport.UPDATE_ONCE


func _line(text: String, x: int, baseline: int, width: int, size: int, color: Color, right := false) -> void:
	var font := ThemeDB.fallback_font
	var measured := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
	var fit := mini(size, floori(size * width / maxf(1, measured)))
	var align := HORIZONTAL_ALIGNMENT_RIGHT if right else HORIZONTAL_ALIGNMENT_LEFT
	draw_string(font, Vector2(x, baseline), text, align, width, fit, color)


func _draw() -> void:
	var offline := status in ["RECONNECTING", "AWAY"]
	var accent := AMBER if alert or status == "FAILED" else Board.MINT if status == "WORKING" else Board.GOLD
	if offline:
		accent = Color("a9c1cb")
	draw_rect(Rect2(0, 0, 1920, 1080), INK)
	_rosette(Vector2(153, 117), 75, accent)
	_line(alert if alert else "M E R I D I A N", 268, 154, 930, 98 if alert else 78, accent)
	_line(address, 1210, 154, 620, 101, Board.PAPER, true)
	draw_line(Vector2(88, 225), Vector2(1832, 225), RULE, 7)
	if not status:
		_rosette(Vector2(1470, 624), 319, RULE)
		_line(agent_name, 80, 650, 1050, 214, Board.PAPER)
		if machine:
			_line(project, 88, 830, 1040, 113, Board.GOLD)
			_line(machine, 88, 984, 1040, 97, Board.PAPER)
		return
	_line(agent_name, 75, 459, 1760, 228, Board.PAPER)
	draw_rect(Rect2(80, 526, 1760, 202), accent)
	_line(status, 119, 680, 1110 if age else 1670, 154, INK)
	if age:
		_line(age, 1240, 680, 556, 147, INK, true)
	_line(project, 84, 884, 1120, 126, Board.PAPER)
	_line(machine, 88, 1016, 1120, 104, Board.GOLD)
	if not offline:
		draw_line(Vector2(1240, 790), Vector2(1240, 1016), RULE, 7)
		_line("%d ACTIVE" % active, 1280, 881, 553, 114, Board.MINT if active else Board.PAPER, true)
		_line("HELPER" if active == 1 else "HELPERS", 1280, 1016, 553, 102, Board.PAPER, true)


func _rosette(centre: Vector2, radius: float, color: Color) -> void:
	draw_arc(centre, radius, 0, TAU, 96, color, 5, true)
	for i in 12:
		var spoke := Vector2.RIGHT.rotated(TAU * i / 12) * radius
		draw_line(centre + spoke * .94, centre + spoke * 1.10, color, 5, true)
		draw_arc(centre + spoke * .4, radius * .5, 0, TAU, 48, color, 4, true)
	draw_circle(centre, radius * .09, Board.PAPER)
