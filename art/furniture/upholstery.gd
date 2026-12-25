extends RefCounted

# Cross sections from the side panel to the crown: radius, depth, occlusion.
# The tight reversal at the shoulder forms a cord between two stitch channels.
const PANEL := [Vector3(1, 0, 0.95), Vector3(0.997, 0.36, 1), Vector3(0.978, 0.56, 0.96),
	Vector3(0.951, 0.665, 0.48), Vector3(0.957, 0.71, 1.4), Vector3(0.951, 0.75, 1.24),
	Vector3(0.934, 0.74, 0.52), Vector3(0.89, 0.81, 0.95), Vector3(0.75, 0.91, 1),
	Vector3(0.56, 0.97, 1), Vector3(0.32, 1, 1), Vector3(0.1, 1, 1)]
const PILLOW := [Vector3(1, 0, 1.45), Vector3(0.995, 0.04, 1.14), Vector3(0.974, 0.06, 0.46),
	Vector3(0.963, 0.16, 0.85), Vector3(0.917, 0.34, 0.95), Vector3(0.87, 0.47, 1),
	Vector3(0.8, 0.6, 1), Vector3(0.72, 0.72, 1), Vector3(0.6, 0.84, 1),
	Vector3(0.47, 0.93, 1), Vector3(0.28, 0.99, 1), Vector3(0.1, 1, 1)]

var _sofa := SurfaceTool.new()
var _pillows := SurfaceTool.new()
var _seed := 0.0


static func twill_material() -> StandardMaterial3D:
	var cloth := preload("res://decor/finishes/felt.tres").duplicate() as StandardMaterial3D
	cloth.resource_name = "Basket twill"
	cloth.uv1_scale = Vector3.ONE / 0.1792
	cloth.albedo_texture = preload("res://decor/furniture/twill_color.res")
	cloth.roughness_texture = cloth.albedo_texture
	cloth.normal_texture = preload("res://decor/furniture/twill_normal.res")
	cloth.vertex_color_use_as_albedo = true
	return cloth


# Dress Meridian's pre-baked walnut plinths and brass legs with puffed twill cushions.
func build(studio: Node) -> void:
	var sofa := studio.get_node("Sofa") as MeshInstance3D
	var pillows := studio.get_node("Pillows") as MeshInstance3D
	var cloth := twill_material()
	for tool: SurfaceTool in [_sofa, _pillows]:
		tool.begin(Mesh.PRIMITIVE_TRIANGLES)
		tool.set_material(cloth)
	# Same mounting centres and yaws as the walnut plinths after wing expansion.
	_settee(-15.18, -1.78, 0.19, 3, "53776b", ["e18254", "eee3ca"])
	_settee(-15.66, 1.58, 2.91, 2, "ead7b7", ["de7447", "ffebcb"])
	_settee(-13.26, 0.03, -1.88, 1, "da7342", ["a8baa4"])
	_settee(15.27, -3.14, -1.03, 1, "da7342", ["b5c4ad"])
	_settee(15.16, -0.96, -2.31, 1, "53776b", ["ed8650"])
	var frame := ArrayMesh.new()
	for surface in sofa.mesh.get_surface_count():
		var finish := sofa.mesh.surface_get_material(surface)
		if finish.resource_name in ["jade", "linen", "rust"]:
			continue
		frame.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, sofa.mesh.surface_get_arrays(surface))
		frame.surface_set_material(frame.get_surface_count()-1, finish)
	for tool: SurfaceTool in [_sofa, _pillows]:
		tool.generate_normals()
		tool.index()
		tool.generate_tangents()
	sofa.mesh = _sofa.commit(frame)
	pillows.mesh = _pillows.commit()


# Build complete sofas/loveseats/armchairs (beveled timber plinth + tapered brass legs +
# puffed twill cushions + pinched throw pillows) and mount Sofa & Pillows onto root.
# Each placement dictionary: {x, z, yaw, seats, dye, throws: Array[String]}.
func build_mounted(root: Node, placements: Array[Dictionary], wood_mat: Material, brass_mat: Material) -> void:
	var cloth := twill_material()
	var plinth_tool := SurfaceTool.new()
	var legs_tool := SurfaceTool.new()
	var hull_tool := SurfaceTool.new()
	plinth_tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	plinth_tool.set_material(wood_mat)
	legs_tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	legs_tool.set_material(brass_mat)
	hull_tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	for tool: SurfaceTool in [_sofa, _pillows]:
		tool.begin(Mesh.PRIMITIVE_TRIANGLES)
		tool.set_material(cloth)
	for spec: Dictionary in placements:
		var x: float = spec["x"]
		var z: float = spec["z"]
		var yaw: float = spec["yaw"]
		var seats: int = spec["seats"]
		var dye: String = spec["dye"]
		var raw_throws: Array = spec.get("throws", [])
		var throws: Array[String] = []
		throws.assign(raw_throws)
		var pose := Transform3D(Basis(Vector3.UP, yaw), Vector3(x, 0.0, z))
		_plinth_and_legs(plinth_tool, legs_tool, hull_tool, pose, seats)
		_settee(x, z, yaw, seats, dye, throws)

	var frame := ArrayMesh.new()
	for tool: SurfaceTool in [legs_tool, plinth_tool]:
		tool.index()
		tool.generate_tangents()
		tool.commit(frame)
	for tool: SurfaceTool in [_sofa, _pillows]:
		tool.generate_normals()
		tool.index()
		tool.generate_tangents()

	var sofa := MeshInstance3D.new()
	sofa.name = "Sofa"
	sofa.gi_mode = GeometryInstance3D.GI_MODE_DYNAMIC
	# Capture clean low-poly trimesh collision from the architectural bounding hulls first.
	hull_tool.generate_normals()
	hull_tool.index()
	sofa.mesh = hull_tool.commit()
	root.add_child(sofa)
	sofa.owner = root
	sofa.create_trimesh_collision()
	for child in sofa.find_children("*", "Node", true, false):
		child.owner = root
	sofa.mesh = _sofa.commit(frame)

	var pillows := MeshInstance3D.new()
	pillows.name = "Pillows"
	pillows.gi_mode = GeometryInstance3D.GI_MODE_DYNAMIC
	pillows.mesh = _pillows.commit()
	root.add_child(pillows)
	pillows.owner = root


# Build puffed basket-twill seat & angled back cushions plus pinched throw pillows
# sized to nestle flush inside open-frame mid-century teak lounge chairs and settees
# (zero plinth/legs — the sculpted timber frames live in static SM_Salon).
# Each placement dictionary: {x, z, yaw, seats, dye, throws: Array[String]}.
func build_open_frame_cushions(root: Node, placements: Array[Dictionary]) -> void:
	var cloth := twill_material()
	for tool: SurfaceTool in [_sofa, _pillows]:
		tool.begin(Mesh.PRIMITIVE_TRIANGLES)
		tool.set_material(cloth)
	for spec: Dictionary in placements:
		var x: float = spec["x"]
		var z: float = spec["z"]
		var yaw: float = spec["yaw"]
		var seats: int = spec["seats"]
		var dye: String = spec["dye"]
		var raw_throws: Array = spec.get("throws", [])
		var throws: Array[String] = []
		throws.assign(raw_throws)
		_open_frame_settee(x, z, yaw, seats, dye, throws)
	for tool: SurfaceTool in [_sofa, _pillows]:
		tool.generate_normals()
		tool.index()
		tool.generate_tangents()
	var sofa := MeshInstance3D.new()
	sofa.name = "Sofa"
	sofa.gi_mode = GeometryInstance3D.GI_MODE_DYNAMIC
	sofa.mesh = _sofa.commit()
	root.add_child(sofa)
	sofa.owner = root
	var pillows := MeshInstance3D.new()
	pillows.name = "Pillows"
	pillows.gi_mode = GeometryInstance3D.GI_MODE_DYNAMIC
	pillows.mesh = _pillows.commit()
	root.add_child(pillows)
	pillows.owner = root


func _open_frame_settee(x: float, z: float, yaw: float, seats: int, dye: String, throws: Array[String]) -> void:
	var pose := Transform3D(Basis(Vector3.UP, yaw), Vector3(x, 0.0, z))
	var seat_w := 0.66
	var half_w := seats * seat_w * 0.5
	var fabric := Color(dye).srgb_to_linear()
	# Seat deck slopes +0.065 upward toward front (+Z); backrest slats rake 0.238 rad back.
	var seat_basis := Basis(Vector3.RIGHT, -PI * 0.5 - 0.065)
	var back_basis := Basis(Vector3.RIGHT, -0.238)
	for i in seats:
		var ox := (i - (seats - 1) * 0.5) * seat_w
		var seat_pose := Transform3D(seat_basis, Vector3(ox, 0.364, 0.020))
		_cushion(pose * seat_pose, Vector3(0.648, 0.630, 0.165), fabric, 0.018, false, 0.425)
		var back_pose := Transform3D(back_basis, Vector3(ox, 0.613, -0.291))
		_cushion(pose * back_pose, Vector3(0.644, 0.465, 0.175), fabric, 0.010, false, 0.425)
	for i in throws.size():
		var hand := -1 if i == 0 else 1
		var lean := Basis.from_euler(Vector3(-0.38, -0.22 * hand, -0.10 * hand))
		var px := (hand * (half_w - 0.22)) if seats > 1 else (0.10 * hand)
		var at := Vector3(px, 0.575, -0.062)
		_cushion(pose * Transform3D(lean, at), Vector3(0.39, 0.37, 0.18), Color(throws[i]).srgb_to_linear(), 0.0, true, 0.425)


func _plinth_and_legs(
	wood: SurfaceTool,
	brass: SurfaceTool,
	hull: SurfaceTool,
	pose: Transform3D,
	seats: int
) -> void:
	var width := seats * 0.78
	var plinth_w := width + 0.306
	var plinth_d := 0.958
	# Beveled walnut/teak plinth matching Meridian's exact Y = 0.124..0.244 silhouette.
	_beveled_plinth(wood, pose, plinth_w, 0.120, plinth_d, 0.124, 0.012)
	# Simple solid collision hull covering plinth, arms, seat, and back.
	_box(hull, pose, Vector3(0.0, 0.34, 0.0), Vector3(plinth_w + 0.04, 0.68, plinth_d + 0.04))
	_box(hull, pose, Vector3(0.0, 0.72, -0.26), Vector3(plinth_w, 0.56, 0.44))
	# Four splayed tapered brushed-brass legs matching Meridian's (width/2 + 0.035, 0.360) stance.
	var lx := width * 0.5 + 0.035
	var lz := 0.360
	for sx: int in [-1, 1]:
		for sz: int in [-1, 1]:
			var foot := Vector3(sx * lx, 0.0, sz * lz)
			var top := Vector3(sx * (lx - 0.022), 0.178, sz * (lz - 0.022))
			_tapered_leg(brass, pose, foot, top, 0.017, 0.028, 12)


func _beveled_plinth(
	tool: SurfaceTool,
	pose: Transform3D,
	w: float,
	h: float,
	d: float,
	y0: float,
	bev: float
) -> void:
	# Three-tier octagonal profile in XZ with chamfered top/bottom rims.
	var hx := w * 0.5
	var hz := d * 0.5
	var c := bev * 0.75
	var levels := [
		[y0, hx - bev, hz - bev],
		[y0 + bev, hx, hz],
		[y0 + h - bev, hx, hz],
		[y0 + h, hx - bev, hz - bev],
	]
	var rings: Array[PackedVector3Array] = []
	for lv: Array in levels:
		var y: float = lv[0]
		var rx: float = lv[1]
		var rz: float = lv[2]
		rings.append(PackedVector3Array([
			Vector3(-rx + c, y, rz), Vector3(rx - c, y, rz),
			Vector3(rx, y, rz - c), Vector3(rx, y, -rz + c),
			Vector3(rx - c, y, -rz), Vector3(-rx + c, y, -rz),
			Vector3(-rx, y, -rz + c), Vector3(-rx, y, rz - c),
		]))
	var n := rings[0].size()
	for r in range(rings.size() - 1):
		var a := rings[r]
		var b := rings[r + 1]
		for i in n:
			var j := (i + 1) % n
			_plinth_quad(tool, pose, a[i], a[j], b[j], b[i])
	# Bottom & top caps (fan around center, CW front-face winding).
	var bot_c := Vector3(0.0, y0, 0.0)
	var top_c := Vector3(0.0, y0 + h, 0.0)
	for i in n:
		var j := (i + 1) % n
		_plinth_tri(tool, pose, bot_c, rings[0][i], rings[0][j], Vector3.DOWN)
		_plinth_tri(tool, pose, top_c, rings[3][j], rings[3][i], Vector3.UP)


func _plinth_quad(tool: SurfaceTool, pose: Transform3D, p0: Vector3, p1: Vector3, p2: Vector3, p3: Vector3) -> void:
	var n_local := (p1 - p0).cross(p3 - p0).normalized()
	if n_local.length_squared() < 1e-6:
		return
	var u_axis := (p1 - p0).normalized()
	var v_axis := n_local.cross(u_axis).normalized()
	var n_world := (pose.basis * n_local).normalized()
	for pt: Vector3 in [p0, p2, p1, p0, p3, p2]:
		tool.set_normal(n_world)
		tool.set_uv(Vector2(pt.dot(u_axis), pt.dot(v_axis)))
		tool.add_vertex(pose * pt)


func _plinth_tri(tool: SurfaceTool, pose: Transform3D, a: Vector3, b: Vector3, c: Vector3, n_local: Vector3) -> void:
	var n_world := (pose.basis * n_local).normalized()
	for pt: Vector3 in [a, b, c]:
		tool.set_normal(n_world)
		tool.set_uv(Vector2(pt.x, pt.z))
		tool.add_vertex(pose * pt)


func _tapered_leg(
	tool: SurfaceTool,
	pose: Transform3D,
	foot: Vector3,
	top: Vector3,
	r_bot: float,
	r_top: float,
	segs: int
) -> void:
	var axis := (top - foot).normalized()
	var ref := Vector3.RIGHT if absf(axis.dot(Vector3.RIGHT)) < 0.9 else Vector3.FORWARD
	var u := axis.cross(ref).normalized()
	var v := axis.cross(u).normalized()
	var bot_ring := PackedVector3Array()
	var top_ring := PackedVector3Array()
	var norms := PackedVector3Array()
	for i in segs:
		var ang := TAU * float(i) / float(segs)
		var dir := u * cos(ang) + v * sin(ang)
		bot_ring.append(foot + dir * r_bot)
		top_ring.append(top + dir * r_top)
		norms.append((pose.basis * dir).normalized())
	var h := foot.distance_to(top)
	var circ := PI * (r_bot + r_top)
	for i in segs:
		var j := (i + 1) % segs
		var u0 := circ * float(i) / float(segs)
		var u1 := circ * float(i + 1) / float(segs)
		var pts: Array[Vector3] = [bot_ring[i], top_ring[j], bot_ring[j], bot_ring[i], top_ring[i], top_ring[j]]
		var ns: Array[Vector3] = [norms[i], norms[j], norms[j], norms[i], norms[i], norms[j]]
		var uvs: Array[Vector2] = [Vector2(u0, 0), Vector2(u1, h), Vector2(u1, 0), Vector2(u0, 0), Vector2(u0, h), Vector2(u1, h)]
		for k in 6:
			tool.set_normal(ns[k])
			tool.set_uv(uvs[k])
			tool.add_vertex(pose * pts[k])
	var down := (pose.basis * (-axis)).normalized()
	for i in segs:
		var j := (i + 1) % segs
		for pt: Vector3 in [foot, bot_ring[i], bot_ring[j]]:
			tool.set_normal(down)
			tool.set_uv(Vector2(pt.x, pt.z))
			tool.add_vertex(pose * pt)


func _box(tool: SurfaceTool, pose: Transform3D, center: Vector3, size: Vector3) -> void:
	var box := BoxMesh.new()
	box.size = size
	tool.append_from(box, 0, pose.translated_local(center))


func _settee(x: float, z: float, yaw: float, seats: int, dye: String, throws: Array[String]) -> void:
	var pose := Transform3D(Basis(Vector3.UP, yaw), Vector3(x, 0, z))
	var width := seats*0.78
	var fabric := Color(dye).srgb_to_linear()
	var flat := Basis(Vector3.RIGHT, -PI/2)
	_cushion(pose * Transform3D(flat, Vector3(0, 0.295, 0)), Vector3(width+0.28, 0.95, 0.17), fabric)
	_cushion(pose.translated_local(Vector3(0, 0.59, -0.407)), Vector3(width+0.04, 0.685, 0.18), fabric)
	for hand: int in [-1, 1]:
		var arm := Transform3D(Basis(Vector3.UP, hand*PI/2), Vector3(hand*(width/2+0.072), 0.492, 0))
		_cushion(pose*arm, Vector3(0.98, 0.5, 0.19), fabric)
	for i in seats:
		var offset := (i-(seats-1)*0.5)*0.78
		var seat := Transform3D(flat, Vector3(offset, 0.439, 0.079))
		_cushion(pose*seat, Vector3(0.778, 0.794, 0.202), fabric, 0.023)
		var back := Transform3D(Basis(Vector3.RIGHT, -0.145), Vector3(offset, 0.759, -0.227))
		_cushion(pose*back, Vector3(0.779, 0.554, 0.235), fabric, 0.012)
	for i in throws.size():
		var hand := -1 if i == 0 else 1
		var lean := Basis.from_euler(Vector3(-0.34, -0.17*hand, -0.09*hand))
		var at := Vector3(hand*(width/2-0.295), 0.702, 0.053)
		_cushion(pose*Transform3D(lean, at), Vector3(0.493, 0.474, 0.244), Color(throws[i]).srgb_to_linear(), 0, true)


func _cushion(pose: Transform3D, size: Vector3, dye: Color, sag := 0.0, loose := false, seat_floor := 0.518) -> void:
	_seed += 2.37
	var tool := _pillows if loose else _sofa
	var profile := PILLOW if loose else PANEL
	var steps := 72 if loose else 32
	var last := PackedVector3Array()
	var colors := PackedColorArray()
	# Sweep from the underside to the face, joining successive contour rings.
	for ring in range(1-profile.size(), profile.size()):
		var section: Vector3 = profile[absi(ring)]
		var loop := PackedVector3Array()
		var tones := PackedColorArray()
		for i in steps:
			var angle := TAU*i/steps
			var p := Vector2.from_angle(angle + 0.14*sin(4*angle))
			var power := 15.0 if loose else 7.0
			p *= section.x / pow(absf(p.x)**power + absf(p.y)**power, 1.0/power)
			var fold := sin(11*angle+_seed+section.x*4) + 0.6*cos(15*angle-_seed)
			var lift := section.y*size.z/2
			if loose:
				# Pinched corners, a dent in the top and gathers trailing in from the welt.
				p *= 0.95 + 0.085*absf(p.x*p.y) + 0.008*fold
				p.y -= 0.096*exp(-22*(p.x-0.13)**2)*maxf(0, p.y)
				lift *= 1.0 - 0.6*absf(p.x*p.y)
				lift *= 1.0 - 0.29*exp(-2*(fold+0.65)**2-18*(section.x-0.81)**2)
			else:
				lift += section.y*section.x**3*(0.002*fold - sag*0.48*exp(-4*(fold+0.35)**2))
				lift -= sag*exp(-4*p.length_squared())
			var point := Vector3(p.x*size.x/2, p.y*size.y/2, signi(ring)*lift)
			var height := (pose*point).y
			if loose and height < seat_floor:
				point += pose.basis.inverse()*Vector3.UP*(seat_floor-height)*0.85
			loop.append(point)
			var shade := smoothstep(0.21, 0.65, height)*0.4+0.6
			if loose:
				shade *= 0.42 + 0.58*smoothstep(seat_floor - 0.008, seat_floor + 0.102, height)
			var tint := (dye*section.z*shade).clamp()
			tint.a = 1.0
			tones.append(tint)
		for i in steps:
			var j := (i+1)%steps
			if not last.is_empty():
				_vertex(tool, pose, last[i], colors[i])
				_vertex(tool, pose, loop[i], tones[i])
				_vertex(tool, pose, loop[j], tones[j])
				_vertex(tool, pose, last[i], colors[i])
				_vertex(tool, pose, loop[j], tones[j])
				_vertex(tool, pose, last[j], colors[j])
			if absi(ring) == profile.size()-1:
				var center := Vector3.BACK*signi(ring)*(size.z/2-sag)
				_vertex(tool, pose, loop[i], tones[i])
				_vertex(tool, pose, center if ring > 0 else loop[j], tones[j])
				_vertex(tool, pose, loop[j] if ring > 0 else center, tones[j])
		last = loop
		colors = tones


func _vertex(tool: SurfaceTool, pose: Transform3D, point: Vector3, color: Color) -> void:
	var uv := Vector2(point.x, point.y)
	tool.set_uv(uv*(1.0-absf(point.z)))
	tool.set_color(color)
	tool.add_vertex(pose*point)
