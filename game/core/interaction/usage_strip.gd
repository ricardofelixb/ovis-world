extends Control

## One small meter per subscription, for choosing where to send work next.
## Each shows the plan's tightest limit. Information only: no focus, no input.

const Usage = preload("usage.gd")
const FloorPicker = preload("res://core/arrival/floor_picker.gd")
const UiTheme = preload("res://core/ui/theme.gd")
const COLUMNS := 3
const MAX_ROWS := 2
const ROW := 54
const GAP := 20
const TITLE := 15
const NOTE := 13
# Ovis warns at the same percents.
const WARN := 65.0
const HIGH := 80.0
const NO_READING := "Usage unavailable"
const PROVIDERS := {"claude":"Claude", "codex":"Codex", "antigravity":"Antigravity", "copilot":"Copilot", "cursor":"Cursor",
	"grok":"Grok", "opencode":"OpenCode", "devin":"Devin", "kimi":"Kimi"}
const KINDS := {"session":"Session", "day":"Day", "week":"Week", "month":"Month"}

class Cell:
	var name := ""
	var order := 0
	## Negative without a current percent.
	var used := -1.0
	var percent := "—"
	var window := {}
	var old := false
	var problem := ""
	var age := -1

var usage: Usage:
	set(value):
		usage = value
		usage.changed.connect(queue_redraw)
## Rows held since the palette opened, so agent rows never move under the pointer.
var rows := 0
## Rows the palette has room for, at most `rows`.
var shown := 0


func _init() -> void:
	mouse_filter = MOUSE_FILTER_IGNORE
	draw.connect(_draw_cells)
	var tick := Timer.new()
	tick.wait_time = 10
	tick.autostart = true
	tick.timeout.connect(queue_redraw)
	add_child(tick)


## Fixes the row count for this opening.
func reserve() -> void:
	rows = 0
	if usage:
		rows = mini(MAX_ROWS, ceili(_plans().size() / float(COLUMNS)))
		if rows == 0 and usage.pending:
			rows = 1


## What the strip says when it has no meters.
func message() -> String:
	return NO_READING if usage.failed else "Reading usage" if usage.waiting else "No subscription limits"


## The meters to show, by provider. With too many, those nearest their limit stay.
func cells() -> Array[Cell]:
	var result: Array[Cell] = []
	var elapsed := usage.elapsed_ms()
	var plans := _plans()
	var names := _names(plans)
	for i in plans.size():
		result.append(_cell(plans[i], names[i], i, elapsed))
	var room := shown * COLUMNS
	if result.size() > room:
		result.sort_custom(func(a: Cell, b: Cell) -> bool: return a.used > b.used if a.used != b.used else a.order < b.order)
		result.resize(room)
		result.sort_custom(func(a: Cell, b: Cell) -> bool: return a.order < b.order)
	return result


func _cell(plan: Dictionary, label: String, order: int, elapsed: int) -> Cell:
	var cell := Cell.new()
	cell.name = label
	cell.order = order
	var windows: Array = plan.windows
	cell.window = tightest(windows, elapsed)
	cell.used = cell.window.get("used", -1.0)
	if cell.used >= 0:
		cell.percent = "%d%%" % roundi(cell.used)
	cell.problem = plan.get("problem", "")
	cell.old = not usage.current or not cell.problem.is_empty()
	if plan.has("age_ms"):
		var age: int = plan.age_ms
		cell.age = age + elapsed
	return cell


# A plan with no limits and no problem has nothing to say here.
func _plans() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var order := PROVIDERS.keys()
	for plan in usage.plans:
		if plan.provider not in order:
			order.append(plan.provider)
	for provider: String in order:
		for plan in usage.plans:
			if plan.provider == provider and (plan.windows or plan.has("problem")):
				result.append(plan)
	return result


static func _names(plans: Array[Dictionary]) -> Array[String]:
	var providers := plans.map(func(plan: Dictionary) -> String: return plan.provider)
	var labels := plans.map(func(plan: Dictionary) -> String:
		var label: String = PROVIDERS.get(plan.provider, str(plan.provider).capitalize())
		var tier: String = plan.get("plan", "")
		if tier and providers.count(plan.provider) > 1:
			label += " · " + tier.left(1).to_upper() + tier.substr(1)
		return label)
	var result: Array[String] = []
	for i in labels.size():
		var label: String = labels[i]
		result.append(label if labels.count(label) == 1 else "%s %d" % [label, labels.slice(0, i + 1).count(label)])
	return result


## The limit with the highest percent, plan-wide first on a tie. A restarted one has no percent.
static func tightest(windows: Array, elapsed: int) -> Dictionary:
	var best := {}
	for window: Dictionary in windows:
		var next := window.duplicate()
		next.used = window.used_percent
		if window.has("resets_in_ms"):
			var left: int = window.resets_in_ms
			next.left = left - elapsed
			if left <= elapsed:
				next.used = -1.0
		if best.is_empty() or next.used > best.used or (next.used == best.used and best.has("scope") and not next.has("scope")):
			best = next
	return best


static func fill(used: float) -> Color:
	var shown := roundi(used)
	return UiTheme.DANGER_BORDER if shown >= HIGH else UiTheme.BRASS if shown >= WARN else UiTheme.MUTED


static func span(ms: int) -> String:
	var minutes := ceili(ms / 60000.0)
	if minutes < 60:
		return "%dm" % minutes
	var hours := roundi(minutes / 60.0)
	return "%dh" % hours if hours < 48 else "%dd" % roundi(hours / 24.0)


## Cells per row. A short row spreads out instead of leaving a hole.
static func columns(count: int, room: int) -> Array[int]:
	var result: Array[int] = []
	var lines := mini(room, ceili(count / float(COLUMNS)))
	for i in lines:
		var share := ceili(count / float(lines - i))
		result.append(share)
		count -= share
	return result


static func title(cell: Cell, width: float) -> String:
	return FloorPicker.fit_name(cell.name, width - _width(cell.percent, TITLE) - 10, TITLE)


static func caption(cell: Cell, width: float) -> String:
	var window := cell.window
	if cell.problem == "expired":
		return FloorPicker.fit_name("Sign in again", width, NOTE)
	if window.is_empty():
		return FloorPicker.fit_name(NO_READING, width, NOTE)
	var kind: String = KINDS.get(window.kind, "Limit")
	var scope: String = window.get("scope", "")
	for note in _notes(cell):
		var room := width - _width(kind + note, NOTE)
		if scope:
			# Keep enough of the scope to recognise it before giving up the time.
			var short := FloorPicker.fit_name(scope, room - _width(" · ", NOTE), NOTE)
			if short.length() >= mini(scope.length(), 6):
				return kind + " · " + short + note
		elif room >= 0:
			return kind + note
	return FloorPicker.fit_name(scope if scope else kind, width, NOTE)


# What follows the limit's name, longest wording first.
static func _notes(cell: Cell) -> Array[String]:
	if cell.used < 0:
		return [" · restarted", ""]
	if cell.problem and cell.age >= 0:
		var age := span(cell.age)
		return [" · read %s ago" % age, " · %s old" % age, ""]
	if cell.window.has("left"):
		var ms: int = cell.window.left
		var left := span(ms)
		return [" · resets in " + left, " · " + left, ""]
	return [""]


static func _width(text: String, px: int) -> float:
	return ThemeDB.fallback_font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, px).x


func _draw_cells() -> void:
	var meters := cells()
	if meters.is_empty():
		_text(Vector2(4, 24), message(), NOTE, UiTheme.MUTED)
	var next := 0
	var y := 0.0
	for count in columns(meters.size(), shown):
		var width := (size.x - 4 - 8 - GAP * (count - 1)) / count
		for i in count:
			_draw_cell(Rect2(4 + i * (width + GAP), y, width, ROW), meters[next])
			next += 1
		y += ROW


func _draw_cell(box: Rect2, cell: Cell) -> void:
	var at := box.position
	var color := fill(cell.used)
	var ink: Color = UiTheme.IVORY if color == UiTheme.MUTED else color
	if cell.old:
		ink = UiTheme.MUTED
		color.a = 0.45
	_text(at + Vector2(0, 14), title(cell, box.size.x), TITLE, UiTheme.MUTED if cell.old else UiTheme.IVORY)
	_text(at + Vector2(box.size.x - _width(cell.percent, TITLE), 14), cell.percent, TITLE, ink)
	var track := Rect2(at + Vector2(0, 21), Vector2(box.size.x, 4))
	draw_rect(track, UiTheme.CONTROL)
	if cell.used > 0:
		track.size.x = maxf(2, track.size.x * cell.used / 100)
		draw_rect(track, color)
	_text(at + Vector2(0, 40), caption(cell, box.size.x), NOTE, UiTheme.MUTED)


func _text(at: Vector2, text: String, px: int, color: Color) -> void:
	draw_string(ThemeDB.fallback_font, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1, px, color)
