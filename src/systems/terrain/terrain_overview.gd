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
## Says what lies on a node (without one: what grid.surfaces has there)
var classifier: SurfaceClassifier = null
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

var _ice: GlacierField = null
## The next row to be read, to be searched for cliffs, and to be measured from
## them (depth = done)
var _row: int = 0
var _found_row: int = 0
var _cliff_row: int = 0
var _field: CliffDistanceField = null
var _bends: PackedFloat32Array = PackedFloat32Array()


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
	begin(ground, ice)
	while not go_on(1 << 62):
		pass


## The same in slices: begin(), then go_on() until it says done
func begin(ground: TerrainGrid, ice: GlacierField) -> void:
	grid = ground
	_ice = ice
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
	_bends.resize(width)
	_row = 0
	_field = null
	_cliff_row = 0


## Until this time (Time.get_ticks_usec). True when the whole mountain is read.
func go_on(until_usec: int) -> bool:
	while _row < depth:
		_read_row(_row, 0, width)
		_row += 1
		if Time.get_ticks_usec() >= until_usec:
			return false
	return measure_cliffs(until_usec)


## How far go_on() has come (0-1)
func get_progress() -> float:
	return (0.8 * float(_row) + 0.2 * float(_cliff_row)) / float(maxi(depth, 1))


## Read part of the mountain again (nodes). later: whether the cliff distances,
## which are measured all together, may wait for measure_cliffs()
func refresh(area: Rect2i, ice: GlacierField, later: bool = false) -> void:
	area = area.intersection(Rect2i(0, 0, width, depth))
	_ice = ice
	for z in range(area.position.y, area.end.y):
		_read_row(z, area.position.x, area.end.x)
	_field = null
	_cliff_row = 0
	if not later:
		measure_cliffs(1 << 62)


## Are the cliff distances out of date?
func has_cliffs_to_measure() -> bool:
	return _cliff_row < depth


## Measure the distances to the cliffs, until this time. True when all are known.
## (Until then those from before stand.)
func measure_cliffs(until_usec: int) -> bool:
	if _cliff_row >= depth:
		return true
	if _field == null:
		_field = CliffDistanceField.new()
		_field.begin(width, depth)
		_found_row = 0
	while _found_row < depth:
		var row := _found_row * width
		for x in range(width):
			if steepest[row + x] >= CLIFF:
				_field.add_cliff(x, _found_row)
		_found_row += 1
		if Time.get_ticks_usec() >= until_usec:
			return false
	if not _field.step(until_usec):
		return false
	while _cliff_row < depth:
		for x in range(width):
			var node := _cliff_row * width + x
			var cliff := _field.nearest_to(x, _cliff_row)
			cliff_distance[node] = FAR if cliff < 0 else position_of(node).distance_to(position_of(cliff))
		_cliff_row += 1
		if _cliff_row < depth and Time.get_ticks_usec() >= until_usec:
			return false
	_field = null
	return true


## Some nodes of a row, a square of the grid at a time
func _read_row(z: int, from: int, to: int) -> void:
	var side := grid.chunk_resolution
	while from < to:
		# (a node belongs to the square its middle vertex lies in)
		var square := Vector2i(from * STEP + STEP / 2, z * STEP + STEP / 2) / side
		var end := mini(to, ceili(float((square.x + 1) * side - STEP / 2) / float(STEP)))
		if grid.has_square(square):
			_read_nodes(z, from, end)
		else:
			_leave_out(z, from, end)
		from = end


func _read_nodes(z: int, from: int, to: int) -> void:
	var ground := grid.heights
	var across := grid.width
	var node := z * width + from
	var corner := (z * across + from) * STEP
	var per_metre := 0.5 / grid.cell_size
	var middle := (STEP / 2) * across + STEP / 2
	for x in range(from, to):
		var most := 0.0
		if x == 0 or z == 0 or x == width - 1 or z == depth - 1:
			# The edge of the mountain
			for dz in range(STEP):
				for dx in range(STEP):
					most = maxf(most, grid.gradient(corner + dz * across + dx).length_squared())
		else:
			for row in range(corner, corner + STEP * across, across):
				for i in range(row, row + STEP):
					var east := ground[i + 1] - ground[i - 1]
					var south := ground[i + across] - ground[i - across]
					var rise := east * east + south * south
					if rise > most:
						most = rise
			most *= per_metre * per_metre
		var gradient := grid.gradient(corner + middle)
		heights[node] = ground[corner + middle]
		gradients[node] = gradient
		slopes[node] = rad_to_deg(atan(gradient.length()))
		steepest[node] = rad_to_deg(atan(sqrt(most)))
		_bends[x - from] = grid.curvature(corner + middle)
		if _ice != null:
			var at := grid.origin + Vector2((corner + middle) % across, (corner + middle) / across) * grid.cell_size
			glacier[node] = 1 if _ice.weight_at(at) >= 0.5 else 0
		else:
			glacier[node] = 0
		if classifier == null:
			surfaces[node] = grid.surfaces[corner + middle]
		node += 1
		corner += STEP
	if classifier != null:
		# (its own copy of the gradients: they stand one after the other)
		classifier.read_surfaces(
			corner + middle - (to - from) * STEP, STEP, to - from,
			gradients.slice(node - (to - from), node), _bends, 0, surfaces, node - (to - from))


## Nodes where there is no ground
func _leave_out(z: int, from: int, to: int) -> void:
	for node in range(z * width + from, z * width + to):
		heights[node] = grid.lowest
		gradients[node] = Vector2.ZERO
		slopes[node] = 0.0
		steepest[node] = 0.0
		surfaces[node] = GameEnums.SurfaceType.ROCK_DRY
		glacier[node] = 0


## Lay the surfaces of the nodes over the vertices they stand for
## (TerrainGrid.surfaces), and over that what the layout of the mountain wants
## at each vertex (TerrainGrid.cover): a first reading for ground that nobody has
## looked at closely. area: only these nodes.
func spread_surfaces(area: Rect2i) -> void:
	area = area.intersection(Rect2i(0, 0, width, depth))
	if not area.has_area():
		return
	var image := Image.create_from_data(width, depth, false, Image.FORMAT_L8, surfaces)
	image = image.get_region(area)
	image.resize(area.size.x * STEP, area.size.y * STEP, Image.INTERPOLATE_NEAREST)
	if area.size.x == width and grid.width == width * STEP and grid.depth == depth * STEP:
		var whole := grid.surfaces.slice(0, area.position.y * STEP * grid.width)
		whole.append_array(image.get_data())
		whole.append_array(grid.surfaces.slice(area.end.y * STEP * grid.width))
		grid.surfaces = whole
	else:
		# (Squares of an odd number of vertices: the last nodes reach to the edge)
		var laid := image.get_data()
		var end := area.end * STEP
		if area.end.x == width:
			end.x = grid.width
		if area.end.y == depth:
			end.y = grid.depth
		for z in range(area.position.y * STEP, end.y):
			var from := mini(z / STEP - area.position.y, area.size.y - 1) * STEP * area.size.x * STEP
			for x in range(area.position.x * STEP, end.x):
				grid.surfaces[z * grid.width + x] = laid[from + mini(x - area.position.x * STEP, area.size.x * STEP - 1)]
	var length := area.size.x * STEP
	for z in range(area.position.y * STEP, area.end.y * STEP):
		var row := z * grid.width + area.position.x * STEP
		if grid.cover.slice(row, row + length).count(0) == length:
			continue
		for i in range(row, row + length):
			if grid.cover[i] != 0:
				grid.surfaces[i] = SurfaceClassifier.COVER_SURFACES[grid.cover[i]]
