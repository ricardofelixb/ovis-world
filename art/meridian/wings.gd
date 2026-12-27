extends RefCounted

# Extend the 3 m structural grid six bays west and two east at pack time.
# Reuse the original atlas islands on each repeated part, like the Folios.
# The bookcase and its salon move together, leaving a room behind the stacks.
const FURNITURE := ["Library", "Books", "Pillows", "Sofa", "Salon", "Rugs", "Bulbs", "Lamps"]
const SHELL := ["Panorama", "Coffers", "Rear", "Curtainwall", "Pause"]
const BAYS := ["Beams", "Reveals", "Curtainwall"]


static func expand(source: ArrayMesh, part: String) -> ArrayMesh:
	if part not in FURNITURE and part not in SHELL and part not in BAYS and part != "Parquet":
		return source
	var mesh := ArrayMesh.new()
	for surface in source.get_surface_count():
		var arrays := source.surface_get_arrays(surface)
		var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var uv: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
		for i in vertices.size():
			var x := vertices[i].x
			if part in FURNITURE:
				if x < -2.6 or (part != "Lamps" and x < 0):
					vertices[i].x -= 10.5
				elif x > 7:
					vertices[i].x += 6
			elif part in SHELL and (absf(x) > 11.7 or part == "Pause"):
				var shift := -18.0 if x < 0 else 6.0
				if part == "Pause":
					shift = -21.5
				vertices[i].x += shift
				if is_equal_approx(uv[i].x, x):
					uv[i].x += shift
		arrays[Mesh.ARRAY_VERTEX] = vertices
		arrays[Mesh.ARRAY_TEX_UV] = uv
		if part == "Library" and source.surface_get_material(surface).resource_name == "walnut":
			_joinery(arrays)
		var flags := 0
		if arrays[Mesh.ARRAY_CUSTOM0] != null:
			flags = Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT
		if part == "Panorama":
			_open_bay(arrays)
		elif part == "Parquet":
			_parquet(arrays)
		elif part in BAYS or part in ["Lamps", "Books", "Library"]:
			_repeat(arrays, part, flags)
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, flags)
		mesh.surface_set_material(surface, source.surface_get_material(surface))
	return mesh


# Each board in the interchange has four separate corners per face. Project
# the grain down stiles and doors, along shelves and across their nosings, and
# write bookcase-local (depth, shelf_y, lateral, face_lat) into CUSTOM0.
static func _joinery(arrays: Array) -> void:
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var uv: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
	var tangents: PackedFloat32Array = arrays[Mesh.ARRAY_TANGENT]
	var custom0 := PackedFloat32Array()
	custom0.resize(vertices.size() * 4)
	for start in range(0, vertices.size(), 24):
		var board := AABB(vertices[start], Vector3.ZERO)
		for i in range(start, start+24):
			board = board.expand(vertices[i])
		var grain := Vector3.UP if board.size.y > 0.1 else Vector3.BACK
		var east := board.get_center().x > 0.0
		var face_x := 16.425 if east else -17.935
		var center_z := -1.32 if east else -0.56
		for i in range(start, start+24):
			var along := Vector3.RIGHT if absf(normals[i].dot(grain)) > 0.9 else grain
			var point := vertices[i] - board.get_center()
			uv[i] = Vector2(point.dot(along), point.dot(normals[i].cross(along)))
			for axis in 3:
				tangents[i*4+axis] = along[axis]
			tangents[i*4+3] = 1
			custom0[i*4] = absf(vertices[i].x - face_x)
			custom0[i*4+1] = vertices[i].y - 0.804
			custom0[i*4+2] = vertices[i].z - center_z
			custom0[i*4+3] = absf(normals[i].z)
	arrays[Mesh.ARRAY_TANGENT] = tangents
	arrays[Mesh.ARRAY_TEX_UV] = uv
	arrays[Mesh.ARRAY_CUSTOM0] = custom0


# Split the continuous north pane and both sill courses into closed boxes.
# Keep the original atlas coordinates everywhere outside the opening, including
# the baked sill. The panorama's first box precedes the curved oculus.
static func _open_bay(arrays: Array) -> void:
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var keep := PackedInt32Array()
	for start in range(0, vertices.size() - 23, 24):
		var box := AABB(vertices[start], Vector3.ZERO)
		for i in range(start, start + 24):
			box = box.expand(vertices[i])
		if box.end.z > -6.8 or box.position.y > 1 or box.size.x < 40:
			continue
		var copy := vertices.size()
		vertices.append_array(vertices.slice(start, start + 24))
		var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
		normals.append_array(normals.slice(start, start + 24))
		arrays[Mesh.ARRAY_NORMAL] = normals
		var tangents: PackedFloat32Array = arrays[Mesh.ARRAY_TANGENT]
		tangents.append_array(tangents.slice(start * 4, (start + 24) * 4))
		arrays[Mesh.ARRAY_TANGENT] = tangents
		for slot: int in [Mesh.ARRAY_TEX_UV, Mesh.ARRAY_TEX_UV2]:
			var uv: PackedVector2Array = arrays[slot]
			uv.append_array(uv.slice(start, start + 24))
			arrays[slot] = uv
		for i in range(start, start + 24):
			var x := vertices[i].x
			var cut := 1.5 if x > 0 else 4.5
			var target := i if x > 0 else copy + i - start
			vertices[target].x = cut
			for j in range(start, start + 24):
				if vertices[j].x == x or normals[j] != normals[i] or vertices[j].y != vertices[i].y or vertices[j].z != vertices[i].z:
					continue
				for slot: int in [Mesh.ARRAY_TEX_UV, Mesh.ARRAY_TEX_UV2]:
					var uv: PackedVector2Array = arrays[slot]
					uv[target] = uv[i].lerp(uv[j], inverse_lerp(x, vertices[j].x, cut))
					arrays[slot] = uv
				break
		arrays[Mesh.ARRAY_VERTEX] = vertices
		for i in indices:
			if i >= start and i < start + 24:
				keep.append(i + copy - start)
		break
	for i in range(0, indices.size(), 3):
		var centre := (vertices[indices[i]] + vertices[indices[i + 1]] + vertices[indices[i + 2]]) / 3
		if centre.z < -6.8 and absf(centre.x - 3) < 0.1:
			continue # centre mullion, brass strip and foot
		keep.append_array(indices.slice(i, i + 3))
	arrays[Mesh.ARRAY_INDEX] = keep


static func _repeat(arrays: Array, part: String, flags := 0) -> void:
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var section := PackedInt32Array()
	var east := PackedInt32Array()
	for i in range(0, indices.size(), 3):
		var a := vertices[indices[i]]
		var b := vertices[indices[i + 1]]
		var c := vertices[indices[i + 2]]
		var centre := (a + b + c) / 3
		if part in BAYS:
			# Don't repeat the continuous sill. Include only the inboard post
			# on each side; the outermost one belongs to the next bay.
			if maxf(absf(a.x - b.x), absf(b.x - c.x)) > 3:
				continue
			if centre.x > 3.115 and centre.x < 6.115:
				section.append_array(indices.slice(i, i + 3))
			if centre.x > 2.885 and centre.x < 5.885:
				east.append_array(indices.slice(i, i + 3))
		elif part == "Lamps":
			if centre.z < -3 and centre.x > 3 and centre.x < 7:
				section.append_array(indices.slice(i, i + 3))
		elif centre.x < 0:
			section.append_array(indices.slice(i, i + 3))
	# The east wing still needs its centre mullion, so cut only the original.
	var full := ArrayMesh.new()
	if part == "Curtainwall":
		var original := arrays.duplicate()
		_open_bay(original)
		full.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, original, [], {}, flags)
	else:
		full.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, flags)
	var tool := SurfaceTool.new()
	tool.create_from(full, 0)
	arrays[Mesh.ARRAY_INDEX] = section
	var tile := ArrayMesh.new()
	tile.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, flags)
	if part == "Lamps":
		for station: Vector3 in preload("res://worlds/meridian/floor.gd").STATIONS.slice(1):
			var frame := Transform3D(Basis(Vector3.UP, deg_to_rad(station.y)), Vector3(station.x, 0, station.z))
			tool.append_from(tile, 0, frame.translated_local(Vector3(-5.2, 0, 3.65)))
	elif part in ["Books", "Library"]:
		# A double-faced library wall, not a blank back behind the salon.
		tool.append_from(tile, 0, Transform3D(Basis(Vector3.UP, PI), Vector3(-37, 0, -1.12)))
		tool.append_from(tile, 0, Transform3D(Basis.IDENTITY, Vector3(-10.8, 0, -0.6)))
	else:
		for x: int in [-33, -30, -27, -24, -21, -18]:
			tool.append_from(tile, 0, Transform3D(Basis.IDENTITY, Vector3.RIGHT * x))
		arrays[Mesh.ARRAY_INDEX] = east
		tile.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		for x: int in [9, 12]:
			tool.append_from(tile, 1, Transform3D(Basis.IDENTITY, Vector3.RIGHT * x))
	tool.deindex()
	tool.index()
	arrays.assign(tool.commit_to_arrays())


# Preserve the oak grain scale and the baked contact shadows under the board,
# cab and both furniture sets. Tile the clear reading bay in the new offices.
static func _parquet(arrays: Array) -> void:
	var tool := SurfaceTool.new()
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var uv: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
	var atlas: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV2]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var sections := [Vector4(-30, -18.5, 7, 3), Vector4(-18.5, -12.25, -8, -1.75),
		Vector4(-12.25, -1.75, 7, 3), Vector4(-1.75, 7, -1.75, 7),
		Vector4(7, 10, 7, 4), Vector4(10, 13, 4, 7), Vector4(13, 18, 7, 12)]
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	for section: Vector4 in sections:
		for i: int in arrays[Mesh.ARRAY_INDEX]:
			var point := vertices[i]
			var x := section.x if point.x < 0 else section.y
			var sample := section.z if point.x < 0 else section.w
			var tex := uv[i]
			var light := atlas[i]
			if normals[i].y > 0.9:
				# The top island runs down V. Interpolate between matching corners.
				for j in vertices.size():
					if vertices[j].x == -point.x and vertices[j].z == point.z and normals[j].y > 0.9:
						light = atlas[i].lerp(atlas[j], inverse_lerp(point.x, -point.x, sample))
				tex.y += point.x - x
			point.x = x
			tool.set_normal(normals[i])
			tool.set_uv(tex)
			tool.set_uv2(light)
			tool.add_vertex(point)
	tool.index()
	tool.generate_tangents()
	arrays.assign(tool.commit_to_arrays())
