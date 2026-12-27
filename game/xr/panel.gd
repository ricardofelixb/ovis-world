extends Node3D
## Eye-relative stereo controls. Hit-test the same rectangles we draw, never
## the mirror window. All controls stay below the rig's tracking-loss cover.

const BUTTON := Vector2(0.48, 0.088)
const INK := Color("eff6ff")
const ACCENT := Color("73f3ce")
const SLATE := Color("102336ed")
var status: Label3D
var hint: Label3D
var _buttons: Array[Label3D] = []
var _dot: Label3D
var _selected := -1
var _disabled: Array[int] = []


func _ready() -> void:
	name = "QuestPanel"
	position.z = -1.1
	_plate(self, Vector2(1.32, 0.15), Vector2(0, -0.49))
	status = _label(Vector2(0, -0.46), 46)
	status.modulate = ACCENT
	hint = _label(Vector2(0, -0.522), 38)
	_dot = _label(Vector2.ZERO, 42)
	_dot.text = "●"
	_dot.render_priority = 124
	_dot.hide()


func _plate(parent: Node3D, size: Vector2, at: Vector2) -> void:
	var plate := MeshInstance3D.new()
	var quad := QuadMesh.new()
	quad.size = size
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.disable_fog = true
	mat.no_depth_test = true
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.render_priority = 121
	mat.albedo_color = SLATE
	plate.mesh = quad
	plate.material_override = mat
	plate.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(plate)
	plate.position = Vector3(at.x, at.y, -0.002)


func _label(at: Vector2, points: int) -> Label3D:
	var label := Label3D.new()
	label.pixel_size = 0.00084
	label.font_size = points
	label.outline_size = 4
	label.no_depth_test = true
	label.render_priority = 123
	label.outline_render_priority = 122
	label.modulate = INK
	label.position = Vector3(at.x, at.y, 0)
	add_child(label)
	return label


func show_choices(labels: PackedStringArray) -> void:
	_selected = -1
	_disabled.clear()
	_dot.hide()
	while _buttons.size() < labels.size():
		var label := _label(Vector2.ZERO, 40)
		_plate(label, BUTTON, Vector2.ZERO)
		_buttons.append(label)
	for i in _buttons.size():
		var item := _buttons[i]
		item.visible = i < labels.size()
		if item.visible:
			item.text = labels[i]
			item.modulate = INK
			item.position = Vector3(0.26 if i % 2 else -0.26, 0.19 - floorf(i * 0.5) * 0.112, 0)


func disable(index: int) -> void:
	if index in _disabled:
		return
	_disabled.append(index)
	var item := _buttons[index]
	item.text = "Unavailable"
	item.modulate = Color("8191a3")
	if _selected == index:
		_selected = -1


func point(origin: Vector3, direction: Vector3) -> int:
	var at := to_local(origin)
	var ray := global_basis.inverse() * direction
	var hit := -1
	_dot.hide()
	if at.z > 0 and ray.z < -0.001:
		var p := at - ray * (at.z / ray.z)
		_dot.position = p
		_dot.show()
		for i in _buttons.size():
			var item := _buttons[i]
			var offset := p - item.position
			if item.visible and i not in _disabled and Rect2(-BUTTON / 2, BUTTON).has_point(Vector2(offset.x, offset.y)):
				hit = i
				break
	_highlight(hit)
	return hit


func clear_pointer() -> void:
	_dot.hide()
	_highlight(-1)


func _highlight(hit: int) -> void:
	if hit != _selected:
		if _selected >= 0:
			_buttons[_selected].modulate = INK
		_selected = hit
		if hit >= 0:
			_buttons[hit].modulate = ACCENT
