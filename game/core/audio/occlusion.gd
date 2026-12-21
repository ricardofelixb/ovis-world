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
