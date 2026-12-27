extends Node3D

const RADIUS := 0.16
const ARC_HALF_WIDTH := 0.009

var _arc := MeshInstance3D.new()
var _trail := ImmediateMesh.new()
var _marker := MeshInstance3D.new()
var _ring := ImmediateMesh.new()
var _cross := ImmediateMesh.new()
var _overlay := MeshInstance3D.new()
var _comfort := ShaderMaterial.new()
var _allow := _ink(Color("79e8c7"))
var _deny := _ink(Color("ffad70"))


func _init() -> void:
	name = "TravelVisuals"
	top_level = true
	_mesh(_arc, "AimArc", _trail)
	_mesh(_marker, "LandingMarker", _ring)
	_ring.surface_begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in 32:
		var a := Vector3.RIGHT.rotated(Vector3.UP, TAU * float(i) / 32.0)
		var b := Vector3.RIGHT.rotated(Vector3.UP, TAU * float(i + 1) / 32.0)
		_quad(_ring, a * RADIUS, b * RADIUS, b * (RADIUS - 0.03), a * (RADIUS - 0.03))
	_ring.surface_end()
	_cross.surface_begin(Mesh.PRIMITIVE_TRIANGLES)
	for side: float in [-1.0, 1.0]:
		var slash := Vector3(side, 1, 0).normalized() * RADIUS
		_ribbon(_cross, -slash, slash, slash.cross(Vector3.BACK).normalized() * 0.02)
	_cross.surface_end()
	var quad := QuadMesh.new()
	quad.size = Vector2(2, 2)
	_mesh(_overlay, "ComfortOverlay", quad)
	_comfort.shader = preload("comfort.gdshader")
	_comfort.render_priority = Material.RENDER_PRIORITY_MAX
	_overlay.material_override = _comfort
	_overlay.ignore_occlusion_culling = true
	# The actual quad is in clip space. Keep its world bounds around the cameras.
	_overlay.extra_cull_margin = 2.0


func present_preview(points: PackedVector3Array, landing: Vector3, allowed: bool, eye: Vector3) -> void:
	_marker.visible = not points.is_empty()
	if not _marker.visible:
		_arc.hide()
		return
	var color := _allow if allowed else _deny
	_marker.material_override = color
	_arc.material_override = color
	if allowed:
		_marker.mesh = _ring
		_marker.transform = Transform3D(Basis.IDENTITY, landing + Vector3.UP * 0.025)
	else:
		_marker.mesh = _cross
		var view := landing.direction_to(eye)
		if view.is_zero_approx():
			view = Vector3.BACK
		var up := Vector3.UP if absf(view.y) < 0.95 else Vector3.FORWARD
		_marker.transform = Transform3D(Basis.looking_at(-view, up), landing + view * 0.04)
	var has_trail := false
	for i in range(1, points.size()):
		var a := points[i - 1]
		var b := points[i]
		var along := a.direction_to(b)
		if along.is_zero_approx():
			continue
		if not has_trail:
			_trail.clear_surfaces()
			_trail.surface_begin(Mesh.PRIMITIVE_TRIANGLES)
			has_trail = true
		var up := Vector3.UP if absf(along.y) < 0.95 else Vector3.FORWARD
		var across := along.cross(up).normalized()
		_ribbon(_trail, a, b, across * ARC_HALF_WIDTH)
		_ribbon(_trail, a, b, along.cross(across) * ARC_HALF_WIDTH)
	if has_trail:
		_trail.surface_end()
	_arc.visible = has_trail


func present_comfort(eye: Vector3, cover: float, vignette: float) -> void:
	_overlay.visible = cover > 0.0 or vignette > 0.0
	if _overlay.visible:
		_overlay.position = eye
		_comfort.set_shader_parameter("cover", cover)
		_comfort.set_shader_parameter("vignette", vignette)


func _mesh(node: MeshInstance3D, label: String, mesh: Mesh) -> void:
	node.name = label
	node.mesh = mesh
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.hide()
	add_child(node)


func _ink(color: Color) -> StandardMaterial3D:
	var ink := StandardMaterial3D.new()
	ink.albedo_color = color
	ink.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	ink.cull_mode = BaseMaterial3D.CULL_DISABLED
	return ink


func _ribbon(mesh: ImmediateMesh, a: Vector3, b: Vector3, across: Vector3) -> void:
	_quad(mesh, a - across, b - across, b + across, a + across)


func _quad(mesh: ImmediateMesh, a: Vector3, b: Vector3, c: Vector3, d: Vector3) -> void:
	mesh.surface_add_vertex(a)
	mesh.surface_add_vertex(b)
	mesh.surface_add_vertex(c)
	mesh.surface_add_vertex(a)
	mesh.surface_add_vertex(c)
	mesh.surface_add_vertex(d)
