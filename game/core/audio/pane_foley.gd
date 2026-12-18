extends RefCounted

# Only the focused terminal's changed cells cross IPC. Count new UTF-8 bytes,
# not JSON framing, scrollback on attach, style changes or cursor motion.
var _cells := PackedInt64Array()
var _cols := 0
var _seq := 0
var _last := 0
var _bytes := 0


func clear() -> void:
	_cells.clear()
	_seq = 0
	_bytes = 0


func _replace(start: int, cells: Array) -> int:
	var count := 0
	for cell: Dictionary in cells:
		var text: String = cell.text
		if _cells[start] != text.hash():
			_cells[start] = text.hash()
			count += text.to_utf8_buffer().size()
		start += 1
	return count


func stroke(frame: Dictionary) -> bool:
	if frame.type == "desk.terminal.status":
		clear()
	elif frame.type == "desk.terminal.grid" and frame.seq > _seq:
		clear()
		_seq = frame.seq
		_cols = frame.cols
		var grid: Array = frame.cells
		_cells.resize(grid.size())
		_replace(0, grid)
		_last = Time.get_ticks_msec() - 300
	elif frame.type == "desk.terminal.rows" and _seq > 0 and frame.seq == _seq + 1:
		_seq = frame.seq
		var added := 0
		for row: Dictionary in frame.rows:
			var cells: Array = row.cells
			var index: int = row.index
			added += _replace(index * _cols, cells)
		if added > 0:
			_bytes += added
			var now := Time.get_ticks_msec()
			# One key per 12 bytes, 4–12 Hz under sustained output. No idle timer.
			if now - _last >= 84 and (_bytes >= 12 or now - _last >= 250):
				_last = now
				_bytes = 0
				return true
	return false
