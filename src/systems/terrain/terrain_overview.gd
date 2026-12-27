class_name TerrainOverview
extends RefCounted
## The whole mountain seen from afar: one node for every 8 m, for whoever has
## to look at all of it at once (the guidebook's lines, avalanche starting
## zones, maps, the far forest). Made from the TerrainGrid while a mountain
## loads, and refreshed under an edit.
##
## Node (x, z) stands for the 4 x 4 vertices from (x * 4, z * 4) on; its height,
## slope and surface are those of vertex (x * 4 + 2, z * 4 + 2).

const STEP := 4
## From this slope on a vertex is a cliff (degrees)
const CLIFF := 70.0
## Distance where no cliff is near
const FAR := 1000.0

var grid: TerrainGrid
var width: int = 0
var depth: int = 0
## Metres between nodes
var step: float = 8.0
## World xz of node (0, 0)
var first: Vector2 = Vector2.ZERO

var heights: PackedFloat32Array = PackedFloat32Array()
## Degrees at the node, and the steepest of its 4 x 4 vertices
var slopes: PackedFloat32Array = PackedFloat32Array()
var steepest: PackedFloat32Array = PackedFloat32Array()
## Metres up per metre east (x) and south (y)
var gradients: PackedVector2Array = PackedVector2Array()
## GameEnums.SurfaceType
var surfaces: PackedByteArray = PackedByteArray()
## 1 on the glacier
var glacier: PackedByteArray = PackedByteArray()
## Metres to the nearest cliff
var cliff_distance: PackedFloat32Array = PackedFloat32Array()


func size() -> int:
	return heights.size()


## Node nearest a point, kept inside the mountain
func node_at(p: Vector3) -> int:
	var x := clampi(roundi((p.x - first.x) / step), 0, width - 1)
	var z := clampi(roundi((p.z - first.y) / step), 0, depth - 1)
	return z * width + x


func position_of(node: int) -> Vector3:
	return Vector3(first.x + float(node % width) * step, heights[node], first.y + float(node / width) * step)


## Read the whole mountain. ice: the glacier on it, if any
func build(ground: TerrainGrid, ice: GlacierField) -> void:
	grid = ground
	width = grid.width / STEP
	depth = grid.depth / STEP
	step = grid.cell_size * STEP
	first = grid.origin + Vector2.ONE * grid.cell_size * STEP * 0.5
	var count := width * depth
	heights.resize(count)
	slopes.resize(count)
	steepest.resize(count)
	gradients.resize(count)
	surfaces.resize(count)
	glacier.resize(count)
	cliff_distance.resize(count)
	refresh(Rect2i(0, 0, width, depth), ice)


## Read part of the mountain again (nodes)
func refresh(area: Rect2i, ice: GlacierField) -> void:
	area = area.intersection(Rect2i(0, 0, width, depth))
	for z in range(area.position.y, area.end.y):
		for x in range(area.position.x, area.end.x):
			var node := z * width + x
			var corner := z * STEP * grid.width + x * STEP
			var middle := corner + (STEP / 2) * grid.width + STEP / 2
			var gradient := grid.gradient(middle)
			heights[node] = grid.heights[middle]
			gradients[node] = gradient
			slopes[node] = rad_to_deg(atan(gradient.length()))
			surfaces[node] = grid.surfaces[middle]
			var most := 0.0
			for dz in range(STEP):
				for dx in range(STEP):
					most = maxf(most, grid.gradient(corner + dz * grid.width + dx).length_squared())
			steepest[node] = rad_to_deg(atan(sqrt(most)))
			if ice != null:
				var at := grid.position_of(middle)
				glacier[node] = 1 if ice.weight_at(Vector2(at.x, at.z)) >= 0.5 else 0
			else:
				glacier[node] = 0
	_measure_cliffs()


func _measure_cliffs() -> void:
	var mask := PackedByteArray()
	mask.resize(size())
	for node in range(size()):
		mask[node] = 1 if steepest[node] >= CLIFF else 0
	var nearest := CliffDistanceField.compute_nearest(width, depth, mask)
	for node in range(size()):
		var cliff := nearest[node]
		cliff_distance[node] = FAR if cliff < 0 else position_of(node).distance_to(position_of(cliff))
