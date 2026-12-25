extends RefCounted

# Modular Meridian-grade architectural bookcase builder with joinery.gdshader support
# (per-board face-centred metric UVs, tangents, CUSTOM0 recess/joint coordinates, and
# non-overlapping uniform-density UV2 for LightmapGI baking).
const BAY_PITCH := 0.76
const ROW_STEP := 0.486
const JOINERY_SHADER := preload("res://decor/furniture/joinery.gdshader")


static func joinery_material(
	wood: StandardMaterial3D,
	tint := Color(0.92, 0.94, 1.0)
) -> ShaderMaterial:
	var boards := ShaderMaterial.new()
	boards.resource_name = "Joinery"
	boards.shader = JOINERY_SHADER
	boards.set_shader_parameter("walnut", wood.albedo_texture)
	boards.set_shader_parameter("pores", wood.normal_texture)
	boards.set_shader_parameter("repeat", Vector2(wood.uv1_scale.x, wood.uv1_scale.y))
	boards.set_shader_parameter("tint", Vector3(tint.r, tint.g, tint.b))
	return boards


static func halo_material(energy := 2.4) -> StandardMaterial3D:
	var diffuser := StandardMaterial3D.new()
	diffuser.resource_name = "halo"
	diffuser.albedo_color = Color("9c6536")
	diffuser.roughness = 0.35
	diffuser.emission_enabled = true
	diffuser.emission = Color("ce8542")
	diffuser.emission_energy_multiplier = energy
	return diffuser


static func bronze_material() -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.resource_name = "bronze"
	mat.albedo_color = Color(0.11, 0.095, 0.082)
	mat.roughness = 0.42
	mat.metallic = 0.78
	return mat


# Each spec in cases:
#   {x: float, z: float, yaw: float, bays: int, rows?: int (default 6),
#    double_sided?: bool (default false), shelf_depth?: float (default 0.41 single / 0.38 double),
#    layouts?: Array[Array[String]] (optional per-face layout overrides)}
# Returns {node: MeshInstance3D, shelves: Array[Dictionary]} where each shelf dict
# can be passed directly to art/furniture/bindery.gd.
static func build_mounted(
	root: Node,
	cases: Array[Dictionary],
	wood_mat: StandardMaterial3D,
	travertine_mat: Material,
	brass_mat: Material,
	halo_mat: Material = null,
	bronze_mat: Material = null,
	wood_tint := Color(0.92, 0.94, 1.0),
	lightmap_size := 1024
) -> Dictionary:
	var builder := _Builder.new()
	var shelves: Array[Dictionary] = []

	for spec: Dictionary in cases:
		var cx: float = spec["x"]
		var cz: float = spec["z"]
		var yaw: float = spec["yaw"]
		var bays: int = spec["bays"]
		var rows: int = spec.get("rows", 6)
		var double_sided: bool = spec.get("double_sided", false)
		var shelf_depth: float = spec.get("shelf_depth", 0.38 if double_sided else 0.41)
		var pose := Transform3D(Basis(Vector3.UP, yaw), Vector3(cx, 0.0, cz))
		var case_faces := builder.add_case(pose, bays, rows, double_sided, shelf_depth)
		var layouts: Array = spec.get("layouts", [])
		for fi in case_faces.size():
			var entry: Dictionary = {
				"face": case_faces[fi],
				"bays": bays,
				"rows": rows,
				"depth": shelf_depth,
			}
			if fi < layouts.size():
				entry["layout"] = layouts[fi]
			shelves.append(entry)

	var mats: Dictionary[String, Material] = {
		"brass": brass_mat,
		"bronze": bronze_mat if bronze_mat else bronze_material(),
		"halo": halo_mat if halo_mat else halo_material(),
		"travertine": travertine_mat,
		"wood": joinery_material(wood_mat, wood_tint),
	}
	var mesh := builder.commit(mats, lightmap_size)

	var library := MeshInstance3D.new()
	library.name = "Library"
	library.mesh = mesh
	library.gi_mode = GeometryInstance3D.GI_MODE_STATIC
	root.add_child(library)
	library.owner = root
	library.create_trimesh_collision()
	for child in library.find_children("*", "Node", true, false):
		child.owner = root

	return {"node": library, "shelves": shelves}


class _Quad:
	var surface: String
	var verts: PackedVector3Array
	var normal: Vector3
	var uvs: PackedVector2Array
	var local_uv: PackedVector2Array
	var tangent: Vector3
	var custom0: Array[Vector4]
	var w: float
	var h: float
	var uv2: PackedVector2Array


class _Builder:
	var quads: Array[_Quad] = []

	func add_case(
		pose: Transform3D,
		bays: int,
		rows: int,
		double_sided: bool,
		shelf_depth: float
	) -> Array[Transform3D]:
		var width := bays * BAY_PITCH + 0.04
		var top_y := 1.309 + (rows - 1) * ROW_STEP
		var back_t := 0.044 if double_sided else 0.052
		# Even bay counts place a stile at local X=0; odd bay counts place a bay center at X=0.
		var lat_shift := 0.38 if (bays % 2 == 1) else 0.0
		var front_z := (back_t * 0.5 + shelf_depth) if double_sided else (shelf_depth + back_t) * 0.5
		var back_z := 0.0 if double_sided else (-front_z + back_t * 0.5)
		var total_d := (2.0 * front_z) if double_sided else (shelf_depth + back_t)

		# Helper: compute bookcase-local depth inward from nearest front face.
		var depth_fn := func(lz: float) -> float:
			if double_sided:
				return minf(absf(front_z - lz), absf(-front_z - lz))
			return absf(front_z - lz)

		# 1) Back panel (full back for single-sided, central spine for double-sided)
		_add_board("wood", pose, Vector3(0.0, top_y * 0.5 - 0.01, back_z),
			Vector3(width, top_y - 0.02, back_t), Vector3.UP, depth_fn, lat_shift, true)

		# 2) Recessed bronze toe-kick plinth (Y = 0.00..0.23)
		var kick_d := total_d - (0.08 if double_sided else 0.06)
		var kick_z := 0.0 if double_sided else (-0.01)
		_add_board("bronze", pose, Vector3(0.0, 0.115, kick_z),
			Vector3(width - 0.06, 0.23, kick_d), Vector3.RIGHT, depth_fn, lat_shift, false)

		# 3) Lower cabinet carcass (Y = 0.23..0.75)
		var cab_d := total_d + (0.04 if double_sided else 0.02)
		var cab_z := 0.0 if double_sided else 0.01
		_add_board("wood", pose, Vector3(0.0, 0.49, cab_z),
			Vector3(width, 0.52, cab_d), Vector3.RIGHT, depth_fn, lat_shift, true)

		# 4) Travertine counter slab (Y = 0.754..0.806, exact 0.806 top!)
		var counter_d := total_d + (0.07 if double_sided else 0.04)
		var counter_z := 0.0 if double_sided else 0.02
		_add_board("travertine", pose, Vector3(0.0, 0.780, counter_z),
			Vector3(width + 0.04, 0.052, counter_d), Vector3.RIGHT, depth_fn, lat_shift, false)

		# 5) Lower cabinet doors + brushed-brass horizontal pulls on each exposed face
		var sides: Array[int] = [1]
		if double_sided:
			sides.append(-1)
		var door_offset := (cab_d * 0.5 + 0.014) if double_sided else (front_z + 0.032)
		var pull_offset := door_offset + 0.026
		for side: int in sides:
			for col in bays:
				var bx := (col - (bays - 1) * 0.5) * BAY_PITCH
				_add_board("wood", pose, Vector3(bx, 0.49, side * door_offset),
					Vector3(BAY_PITCH - 0.009, 0.49, 0.032), Vector3.UP, depth_fn, lat_shift, true)
				_add_board("brass", pose, Vector3(bx, 0.61, side * pull_offset),
					Vector3(0.112, 0.013, 0.022), Vector3.RIGHT, depth_fn, lat_shift, false)

		# 6) Vertical stiles + delicate brushed-brass front edge inlays
		var stile_h := top_y - 0.80
		var stile_d := (2.0 * front_z + 0.01) if double_sided else (shelf_depth + 0.01)
		var stile_z := 0.0 if double_sided else (front_z - stile_d * 0.5 + 0.005)
		for i in bays + 1:
			var sx := (i - bays * 0.5) * BAY_PITCH
			_add_board("wood", pose, Vector3(sx, 0.80 + stile_h * 0.5, stile_z),
				Vector3(0.037, stile_h, stile_d), Vector3.UP, depth_fn, lat_shift, true)
			for side: int in sides:
				_add_board("brass", pose, Vector3(sx, 0.80 + stile_h * 0.5, side * (front_z + 0.009)),
					Vector3(0.010, stile_h, 0.012), Vector3.UP, depth_fn, lat_shift, false)

		# 7) Horizontal shelves + recessed warm halo cove diffuser strips under each shelf
		var shelf_w := width
		var shelf_span_d := (2.0 * front_z) if double_sided else shelf_depth
		var shelf_z := 0.0 if double_sided else (front_z - shelf_depth * 0.5)
		for r in range(1, rows + 1):
			var s_top := 1.309 + (r - 1) * ROW_STEP
			var s_mid := s_top - 0.019
			_add_board("wood", pose, Vector3(0.0, s_mid, shelf_z),
				Vector3(shelf_w, 0.038, shelf_span_d), Vector3.RIGHT, depth_fn, lat_shift, true)
			for side: int in sides:
				var halo_z := side * (front_z - 0.031)
				_add_board("halo", pose, Vector3(0.0, s_top - 0.038 - 0.0065, halo_z),
					Vector3(width - 0.04, 0.013, 0.024), Vector3.RIGHT, depth_fn, lat_shift, false)

		# Return exact face transforms (+X along shelf, +Z out into room) for bindery.gd
		var faces: Array[Transform3D] = []
		faces.append(pose.translated_local(Vector3(0.0, 0.0, front_z)))
		if double_sided:
			faces.append(pose.translated_local(Vector3(0.0, 0.0, -front_z)).rotated_local(Vector3.UP, PI))
		return faces

	func _add_board(
		surface: String,
		pose: Transform3D,
		center: Vector3,
		size: Vector3,
		grain_local: Vector3,
		depth_fn: Callable,
		lat_shift: float,
		is_joinery: bool
	) -> void:
		var hx := size.x * 0.5
		var hy := size.y * 0.5
		var hz := size.z * 0.5
		# 6 box faces: [normal_local, 4 corners in CCW order when viewed from outside]
		var faces := [
			[Vector3.BACK, [Vector3(-hx, -hy, hz), Vector3(hx, -hy, hz), Vector3(hx, hy, hz), Vector3(-hx, hy, hz)]],
			[Vector3.FORWARD, [Vector3(hx, -hy, -hz), Vector3(-hx, -hy, -hz), Vector3(-hx, hy, -hz), Vector3(hx, hy, -hz)]],
			[Vector3.RIGHT, [Vector3(hx, -hy, hz), Vector3(hx, -hy, -hz), Vector3(hx, hy, -hz), Vector3(hx, hy, hz)]],
			[Vector3.LEFT, [Vector3(-hx, -hy, -hz), Vector3(-hx, -hy, hz), Vector3(-hx, hy, hz), Vector3(-hx, hy, -hz)]],
			[Vector3.UP, [Vector3(-hx, hy, hz), Vector3(hx, hy, hz), Vector3(hx, hy, -hz), Vector3(-hx, hy, -hz)]],
			[Vector3.DOWN, [Vector3(-hx, -hy, -hz), Vector3(hx, -hy, -hz), Vector3(hx, -hy, hz), Vector3(-hx, -hy, hz)]],
		]
		var basis := pose.basis
		for f: Array in faces:
			var n_loc: Vector3 = f[0]
			var corners: Array = f[1]
			var along_loc := Vector3.BACK if absf(n_loc.dot(grain_local)) > 0.9 else grain_local
			if absf(n_loc.dot(along_loc)) > 0.9:
				along_loc = Vector3.RIGHT
			var bitan_loc := n_loc.cross(along_loc).normalized()
			var n_world := (basis * n_loc).normalized()
			var t_world := (basis * along_loc).normalized()
			var q := _Quad.new()
			q.surface = surface
			q.normal = n_world
			q.tangent = t_world
			q.verts = PackedVector3Array()
			q.uvs = PackedVector2Array()
			q.local_uv = PackedVector2Array()
			q.custom0 = []
			var min_u := INF
			var max_u := -INF
			var min_v := INF
			var max_v := -INF
			for ci in 4:
				var rel: Vector3 = corners[ci]
				var p_loc := center + rel
				var p_world := pose * p_loc
				var u := rel.dot(along_loc)
				var v := rel.dot(bitan_loc)
				min_u = minf(min_u, u)
				max_u = maxf(max_u, u)
				min_v = minf(min_v, v)
				max_v = maxf(max_v, v)
				q.verts.append(p_world)
				q.local_uv.append(Vector2(u, v))
				q.uvs.append(Vector2(u, v) if is_joinery else Vector2(p_loc.dot(along_loc), p_loc.dot(bitan_loc)))
				if is_joinery:
					var d: float = depth_fn.call(p_loc.z)
					var sy := p_loc.y - 0.804
					var lat := p_loc.x + lat_shift
					var face_lat := absf(n_loc.x)
					q.custom0.append(Vector4(d, sy, lat, face_lat))
			q.w = maxf(0.004, max_u - min_u)
			q.h = maxf(0.004, max_v - min_v)
			for ci in 4:
				q.local_uv[ci] = Vector2((q.local_uv[ci].x - min_u) / q.w, (q.local_uv[ci].y - min_v) / q.h)
			quads.append(q)

	func _pack_uv2() -> void:
		# Shelf-pack all box faces across the entire Library mesh into non-overlapping [0, 1]^2
		# with uniform metric texel density and generous gutter padding.
		var order: Array[int] = []
		order.resize(quads.size())
		var total_area := 0.0
		for i in quads.size():
			order[i] = i
			total_area += (quads[i].w + 0.03) * (quads[i].h + 0.03)
		order.sort_custom(func(a: int, b: int) -> bool:
			var ha := maxf(quads[a].w, quads[a].h)
			var hb := maxf(quads[b].w, quads[b].h)
			return ha > hb
		)
		var side := maxf(2.0, sqrt(total_area * 1.35))
		while true:
			var pad := maxf(0.015, side * 0.0045)
			var cx := pad
			var cy := pad
			var row_h := 0.0
			var fits := true
			for idx: int in order:
				var q := quads[idx]
				var qw := q.w
				var qh := q.h
				if cx + qw + pad > side:
					cx = pad
					cy += row_h + pad
					row_h = 0.0
				if cy + qh + pad > side or cx + qw + pad > side:
					fits = false
					break
				var u0 := cx / side
				var v0 := cy / side
				var du := qw / side
				var dv := qh / side
				q.uv2 = PackedVector2Array([
					Vector2(u0 + q.local_uv[0].x * du, v0 + q.local_uv[0].y * dv),
					Vector2(u0 + q.local_uv[1].x * du, v0 + q.local_uv[1].y * dv),
					Vector2(u0 + q.local_uv[2].x * du, v0 + q.local_uv[2].y * dv),
					Vector2(u0 + q.local_uv[3].x * du, v0 + q.local_uv[3].y * dv),
				])
				cx += qw + pad
				row_h = maxf(row_h, qh)
			if fits:
				return
			side *= 1.15

	func commit(mats: Dictionary[String, Material], lightmap_size: int) -> ArrayMesh:
		_pack_uv2()
		var mesh := ArrayMesh.new()
		mesh.lightmap_size_hint = Vector2i.ONE * lightmap_size
		# Surface order matches Meridian: brass, bronze, halo, travertine, wood.
		for surf_name: String in ["brass", "bronze", "halo", "travertine", "wood"]:
			var verts := PackedVector3Array()
			var norms := PackedVector3Array()
			var uvs := PackedVector2Array()
			var uv2s := PackedVector2Array()
			var tans := PackedFloat32Array()
			var cust := PackedFloat32Array()
			var idx := PackedInt32Array()
			var is_wood := surf_name == "wood"
			for q: _Quad in quads:
				if q.surface != surf_name:
					continue
				var base := verts.size()
				for ci in 4:
					verts.append(q.verts[ci])
					norms.append(q.normal)
					uvs.append(q.uvs[ci])
					uv2s.append(q.uv2[ci])
					tans.append(q.tangent.x)
					tans.append(q.tangent.y)
					tans.append(q.tangent.z)
					tans.append(1.0)
					if is_wood:
						var c := q.custom0[ci]
						cust.append(c.x)
						cust.append(c.y)
						cust.append(c.z)
						cust.append(c.w)
				# Flip winding for Godot's clockwise front-face convention (CCW outside -> 0,2,1 and 0,3,2).
				idx.append(base + 0)
				idx.append(base + 2)
				idx.append(base + 1)
				idx.append(base + 0)
				idx.append(base + 3)
				idx.append(base + 2)
			if verts.is_empty():
				continue
			var arrays := []
			arrays.resize(Mesh.ARRAY_MAX)
			arrays[Mesh.ARRAY_VERTEX] = verts
			arrays[Mesh.ARRAY_NORMAL] = norms
			arrays[Mesh.ARRAY_TEX_UV] = uvs
			arrays[Mesh.ARRAY_TEX_UV2] = uv2s
			arrays[Mesh.ARRAY_TANGENT] = tans
			arrays[Mesh.ARRAY_INDEX] = idx
			var flags := 0
			if is_wood:
				arrays[Mesh.ARRAY_CUSTOM0] = cust
				flags = Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT
			mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, flags)
			mesh.surface_set_material(mesh.get_surface_count() - 1, mats[surf_name])
		return mesh
