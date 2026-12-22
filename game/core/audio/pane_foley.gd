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


# Pure helper safe to call on WorkerThreadPool. Pre-hashes cell texts so the
# main thread never iterates thousands of cell Dictionaries on terminal scrolls.
static func hash_frame(frame: Dictionary) -> void:
	var kind: String = str(frame.get("type", ""))
	if kind == "desk.terminal.grid":
		var raw_runs: Variant = frame.get("runs")
		if raw_runs is Array and frame.has("cols") and frame.has("rows"):
			var cols: int = frame.cols
			var rows: int = frame.rows
			var grid_runs: Array = raw_runs
			frame["_foley_grid"] = _hash_grid_runs(grid_runs, cols, rows)
			return
		var raw_cells: Variant = frame.get("cells")
		if not (raw_cells is Array):
			return
		var grid_cells: Array = raw_cells
		frame["_foley_grid"] = _hash_cells(grid_cells)
	elif kind == "desk.terminal.rows":
		var raw_rows: Variant = frame.get("rows")
		if not (raw_rows is Array):
			return
		var rows_arr: Array = raw_rows
		var frame_cols: int = frame.get("cols", 0)
		var hashes: Array[PackedInt64Array] = []
		var indices := PackedInt32Array()
		hashes.resize(rows_arr.size())
		indices.resize(rows_arr.size())
		for i in rows_arr.size():
			var row: Dictionary = rows_arr[i]
			indices[i] = row.index
			if row.has("runs"):
				if frame_cols <= 0:
					return
				var row_runs: Array = row.runs
				hashes[i] = _hash_row_runs(row_runs, frame_cols)
			else:
				var row_cells: Array = row.cells
				hashes[i] = _hash_cells(row_cells)
		frame["_foley_indices"] = indices
		frame["_foley_rows"] = hashes


static func _fill_row_runs(out: PackedInt64Array, offset: int, runs: Array, cols: int) -> void:
	for raw_run: Variant in runs:
		var run: Array = raw_run
		if run.size() < 2:
			continue
		var x: int = run[0]
		if x < 0 or x >= cols:
			continue
		var text: String = str(run[1])
		var single_w: int = run[5] if run.size() > 5 else 0
		if single_w > 0:
			if not text.is_empty() and text != " " and not text.strip_edges().is_empty():
				out[offset + x] = text.hash()
		else:
			var count := mini(text.length(), cols - x)
			for i in count:
				var code := text.unicode_at(i)
				if code == 32:
					continue
				var ch := text.substr(i, 1)
				if code > 32 and code <= 126:
					out[offset + x + i] = ch.hash()
				elif not ch.strip_edges().is_empty():
					out[offset + x + i] = ch.hash()


static func _hash_row_runs(runs: Array, cols: int) -> PackedInt64Array:
	var out := PackedInt64Array()
	out.resize(cols)
	_fill_row_runs(out, 0, runs, cols)
	return out


static func _hash_grid_runs(grid_runs: Array, cols: int, rows: int) -> PackedInt64Array:
	var out := PackedInt64Array()
	out.resize(cols * rows)
	for y in mini(rows, grid_runs.size()):
		var row_runs: Array = grid_runs[y]
		_fill_row_runs(out, y * cols, row_runs, cols)
	return out


static func _hash_cells(cells: Array) -> PackedInt64Array:
	var n := cells.size()
	var out := PackedInt64Array()
	out.resize(n)
	for i in n:
		var cell: Dictionary = cells[i]
		var text: String = cell.text
		if text.is_empty() or text == " ":
			out[i] = 0
		else:
			out[i] = 0 if text.strip_edges().is_empty() else text.hash()
	return out


func _replace_hashes(start: int, hashes: PackedInt64Array, now: int) -> int:
	var added := 0
	var redraw := false
	for i in hashes.size():
		var previous := _cells[start]
		var glyph := hashes[i]
		if previous == glyph:
			start += 1
			continue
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


# A negative result marks an edit or scroll. Still apply the entire frame.
func _replace(start: int, cells: Array, now: int) -> int:
	return _replace_hashes(start, _hash_cells(cells), now)


func appended_glyphs(frame: Dictionary, now := Time.get_ticks_msec()) -> int:
	if frame.type == "desk.terminal.status":
		clear()
	elif frame.type == "desk.terminal.grid" and frame.seq > _seq:
		clear()
		_seq = frame.seq
		_cols = frame.cols
		var pre: Variant = frame.get("_foley_grid")
		if pre is PackedInt64Array:
			var hashes: PackedInt64Array = pre
			_cells.resize(hashes.size())
			_replace_hashes(0, hashes, now)
		elif frame.has("runs"):
			var rows_count: int = frame.rows
			var grid_runs: Array = frame.runs
			var hashes := _hash_grid_runs(grid_runs, _cols, rows_count)
			_cells.resize(hashes.size())
			_replace_hashes(0, hashes, now)
		else:
			var grid: Array = frame.cells
			_cells.resize(grid.size())
			_replace(0, grid, now)
	elif frame.type == "desk.terminal.rows" and _seq > 0 and frame.seq == _seq + 1:
		_seq = frame.seq
		var added := 0
		var redraw := false
		var pre_rows: Variant = frame.get("_foley_rows")
		var pre_idx: Variant = frame.get("_foley_indices")
		if pre_rows is Array and pre_idx is PackedInt32Array:
			var rows_arr: Array = pre_rows
			var indices: PackedInt32Array = pre_idx
			for i in indices.size():
				var hashes: PackedInt64Array = rows_arr[i]
				var count := _replace_hashes(indices[i] * _cols, hashes, now)
				if count < 0:
					redraw = true
				added += count
		else:
			for row: Dictionary in frame.rows:
				var index: int = row.index
				var count: int
				if row.has("runs"):
					var row_runs: Array = row.runs
					count = _replace_hashes(index * _cols, _hash_row_runs(row_runs, _cols), now)
				else:
					var cells: Array = row.cells
					count = _replace(index * _cols, cells, now)
				if count < 0:
					redraw = true
				added += count
		if not redraw and added > 0:
			return added
	return 0


func stroke(frame: Dictionary, now := Time.get_ticks_msec()) -> bool:
	var added := appended_glyphs(frame, now)
	# Never accumulate small refreshes or schedule sounds after output stops.
	if added >= MIN_GLYPHS and now >= _next_stroke:
		_next_stroke = now + randi_range(1200, 3000)
		return true
	return false
