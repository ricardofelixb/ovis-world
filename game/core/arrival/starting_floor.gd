extends RefCounted

const Seating = preload("res://core/presentation/seating.gd")
const PATH := "user://starting-floor.json"

var _seats: Seating
var _path: String
var _machine := ""
var _ordinal := 0


func _init(seats: Seating, path := PATH) -> void:
	_seats = seats
	_path = path
	if path.is_empty():
		return
	var file := FileAccess.open(path, FileAccess.READ)
	if not file or file.get_length() > 256:
		return
	var json := JSON.new()
	if json.parse(file.get_as_text()) != OK or not json.data is Dictionary:
		return
	var data: Dictionary = json.data
	if data.size() != 2 or not data.get("machine") is String or not data.get("ordinal") is float:
		return
	var id: String = data.machine
	var part: float = data.ordinal
	if id.length() == 64 and ("0x" + id).is_valid_hex_number(true) \
		and part >= 1 and part <= 1_000_000 and part == floorf(part):
		_machine = id.to_lower()
		_ordinal = int(part)


func can_star(number: int) -> bool:
	return not _path.is_empty() and not _seats.floor_machine(number).strip_edges().is_empty()


# Only the opening lift may substitute a primary floor for missing overflow.
func resolve(fallback := false) -> int:
	if not _ordinal:
		return 0
	var first := 0
	var part := 0
	for number in range(1, _seats.floor_count + 1):
		var owner := _seats.floor_machine(number)
		if owner.strip_edges().is_empty() or owner.sha256_text() != _machine:
			continue
		if not first:
			first = number
		part += 1
		if part == _ordinal:
			return number
	return first if fallback else 0


func toggle(number: int) -> bool:
	if not can_star(number):
		return false
	if number == resolve():
		if DirAccess.remove_absolute(_path) != OK:
			return false
		_machine = ""
		_ordinal = 0
		return true
	var owner := _seats.floor_machine(number)
	var part := 1
	for earlier in range(1, number):
		if _seats.floor_machine(earlier) == owner:
			part += 1
	var id := owner.sha256_text()
	# Keep the old star (on disk and on screen) until replacement succeeds.
	var temp := _path + ".tmp"
	var file := FileAccess.open(temp, FileAccess.WRITE)
	if not file:
		return false
	var stored := file.store_string(JSON.stringify({"machine":id, "ordinal":part}))
	file.flush()
	var error := file.get_error()
	file.close()
	if not stored or error != OK or DirAccess.rename_absolute(temp, _path) != OK:
		DirAccess.remove_absolute(temp)
		return false
	_machine = id
	_ordinal = part
	return true
