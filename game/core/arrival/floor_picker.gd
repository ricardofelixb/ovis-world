extends CanvasLayer

signal chosen(number: int)
signal cancelled

var _floors: Array[PackedStringArray] = []
var _current := 1
var _selected := 1
var _reduced := false


func _init() -> void:
	hide()
	layer = 4


func open(current: int, floors: Array[PackedStringArray], reduced: bool) -> void:
	_reduced = reduced
	_selected = current
	update_floors(current, floors)
	show()


func update_floors(current: int, floors: Array[PackedStringArray]) -> void:
	_current = current
	_floors = floors
	_select(_selected)


func close() -> void:
	hide()


func _select(number: int) -> void:
	_selected = clampi(number, 1, _floors.size())


# Desktop owns cursor capture and forwards events before its world actions.
func handle(event: InputEvent) -> bool:
	if not visible:
		return false
	if event.is_action_pressed("ui_cancel") or event.is_action_pressed("back_out"):
		close()
		cancelled.emit()
	elif event.is_action_pressed("activate") or event.is_action_pressed("interact"):
		close()
		chosen.emit(_selected)
	elif event.is_action_pressed("ui_down", true):
		_select(_selected + 1)
	elif event.is_action_pressed("ui_up", true):
		_select(_selected - 1)
	return true
