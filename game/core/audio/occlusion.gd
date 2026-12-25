extends RefCounted

const Floor = preload("res://worlds/meridian/floor.gd")

enum Barrier { CLEAR, GLASS, SOLID }
const CUTOFF_HZ: Array[float] = [20500.0, 3200.0, 1100.0]
const GAIN_DB: Array[float] = [0.0, -2.5, -6.0]
static var _solid := Floor.partition_bounds(Floor.OPAQUE_PARTITIONS)
static var _glass := Floor.partition_bounds(Floor.GLASS_PARTITIONS)


# Project onto the floor plan. Count only the strongest barrier, even
# across the whole studio, so the distant carrels stay intelligible.
static func between(listener: Vector3, source: Vector3) -> Barrier:
	listener.y = 1.0
	source.y = 1.0
	for wall in _solid:
		if wall.intersects_segment(listener, source) != null:
			return Barrier.SOLID
	for pane in _glass:
		if pane.intersects_segment(listener, source) != null:
			return Barrier.GLASS
	return Barrier.CLEAR


# Sample a narrow fan toward the doorway. Only a path that clears every
# partition restores detail. A second pane can't cancel the first one.
static func doorway_leak(listener: Vector3, source: Vector3, barrier: Barrier) -> float:
	if barrier == Barrier.CLEAR:
		return 0.0
	var wall := _solid[0] if barrier == Barrier.SOLID else _glass[2]
	var normal := Vector3.RIGHT if barrier == Barrier.SOLID else Vector3.BACK
	var middle := wall.get_center().dot(normal)
	if (listener.dot(normal) - middle) * (source.dot(normal) - middle) >= 0:
		return 0.0
	var axis := Vector3.BACK if barrier == Barrier.SOLID else Vector3.RIGHT
	var jamb := _solid[1] if barrier == Barrier.SOLID else _glass[3]
	var center := (wall.end + jamb.position).dot(axis) * 0.5
	var ray := source - listener
	var crossing := listener + ray * ((middle - listener.dot(normal)) / ray.dot(normal))
	var reach := minf(0.55, absf(ray.dot(normal)) * 0.075)
	var spread := axis * clampf(center - crossing.dot(axis), -reach, reach)
	for i in range(1, 7):
		var shift := spread * (i / 6.0)
		if between(listener + shift, source + shift) == Barrier.CLEAR:
			return (7 - i) / 7.0
	return 0.0
