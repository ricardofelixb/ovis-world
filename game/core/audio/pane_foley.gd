extends RefCounted

# Negative entries hold the repaint deadline for a cleared cell. Repeated
# blanks must not extend it or later output could stay silent indefinitely.
const REPAINT_MS := 300
const MIN_GLYPHS := 12
var _cells := PackedInt64Array()
var _cols := 0
var _seq := 0
var _next_stroke := 0


func clear() -> void:
	_cells.clear()
	_seq = 0
	_next_stroke = 0


# A negative result marks an edit or scroll. Still apply the entire frame.
func _replace(start: int, cells: Array, now: int) -> int:
	var added := 0
	var redraw := false
	for cell: Dictionary in cells:
		var text: String = cell.text
		var previous := _cells[start]
		var glyph := 0 if text.strip_edges().is_empty() else text.hash()
		if previous < 0 and now >= -previous:
			previous = 0
		if glyph == 0:
			glyph = -(now + REPAINT_MS) if previous > 0 else previous
		if previous != 0 and previous != glyph:
			redraw = true
		if previous == 0 and glyph != 0:
			added += 1
		_cells[start] = glyph
		start += 1
	return -1 if redraw else added


func stroke(frame: Dictionary, now := Time.get_ticks_msec()) -> bool:
	if frame.type == "desk.terminal.status":
		clear()
	elif frame.type == "desk.terminal.grid" and frame.seq > _seq:
		clear()
		_seq = frame.seq
		_cols = frame.cols
		var grid: Array = frame.cells
		_cells.resize(grid.size())
		_replace(0, grid, now)
	elif frame.type == "desk.terminal.rows" and _seq > 0 and frame.seq == _seq + 1:
		_seq = frame.seq
		var added := 0
		var redraw := false
		for row: Dictionary in frame.rows:
			var index: int = row.index
			var cells: Array = row.cells
			var count := _replace(index * _cols, cells, now)
			if count < 0:
				redraw = true
			added += count
		# Never accumulate small refreshes or schedule sounds after output stops.
		if not redraw and added >= MIN_GLYPHS and now >= _next_stroke:
			_next_stroke = now + randi_range(1200, 3000)
			return true
	return false
