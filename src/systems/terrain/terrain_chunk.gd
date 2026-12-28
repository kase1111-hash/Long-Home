class_name TerrainChunk
extends RefCounted
## One square of the mountain, and what has been worked out about its ground:
## which way each vertex falls, how it bends, how far the next cliff is, and
## where the cliffs, the places to come to rest and the places for a rope are.
## The heights and surfaces themselves are in the TerrainGrid.
##
## It is worked out in stages, each of which can stop after any row and go on
## later (TerrainService decides when): the shape, the surfaces, then the cliffs
## within reach, for which the shapes of the chunks round it must be known. Each
## stage asks nothing but the grid and those shapes, so a chunk comes out the
## same whenever and in whatever order the work is done. Once made it is kept:
## about 21 bytes a vertex.
##
## A place in the packed arrays is z * resolution + x, x and z counted in the
## chunk; the lists hold vertices of the grid.

# =============================================================================
# CONSTANTS
# =============================================================================

## Distance reported when no cliff is near
const NO_CLIFF_DISTANCE := 1000.0

## Cliffs are looked for this far away (metres, along the axes)
const CLIFF_REACH := 50.0

## A place to come to rest is this far from any cliff at least (metres), and
## bends less than this (it is a hollow, or flat)
const EXIT_CLEARANCE := 10.0
const EXIT_CURVATURE := 0.2

## The work that is done: nothing, the shape of the ground, its surfaces too, all
enum Stage { NOTHING, SHAPE, SURFACES, ALL }

# =============================================================================
# PROPERTIES
# =============================================================================

## Chunk position in chunk grid coordinates
var chunk_coords: Vector2i = Vector2i.ZERO

## World position of its north-western corner (y = 0)
var world_origin: Vector3 = Vector3.ZERO

## Side in metres, vertices along a side, and metres between them
var chunk_size: float = 64.0
var resolution: int = 32
var cell_size: float = 2.0

var grid: TerrainGrid = null
## Its north-western vertex, and the vertices along its sides as a box
var first_vertex: int = 0
var corner: Vector2i = Vector2i.ZERO

var stage: int = Stage.NOTHING

## Metres up per metre east and south, and how the ground bends (TerrainGrid)
var gradients: PackedVector2Array = PackedVector2Array()
var curvatures: PackedFloat32Array = PackedFloat32Array()
## Metres to the nearest cliff, and which vertex that is (-1 = none in reach).
## Every cliff within CLIFF_REACH is seen, and of those further away some
var cliff_distances: PackedFloat32Array = PackedFloat32Array()
var nearest_cliffs: PackedInt32Array = PackedInt32Array()

## Vertices that are cliffs, that need a rope, and where a slide can come to
## rest, row by row from the north; of the last, where each row begins
var cliffs: PackedInt32Array = PackedInt32Array()
var ropes: PackedInt32Array = PackedInt32Array()
var exits: PackedInt32Array = PackedInt32Array()
var exit_rows: PackedInt32Array = PackedInt32Array()

## Lowest and highest vertex (metres)
var min_elevation: float:
	get:
		return _range().x
var max_elevation: float:
	get:
		return _range().y

## Where the stage that is being worked on has come to
var _row: int = 0
var _field: CliffDistanceField = null
var _window: Rect2i = Rect2i()
var _lowest_and_highest: Vector2 = Vector2.INF


func _init(coords: Vector2i, ground: TerrainGrid, square: Vector2i) -> void:
	chunk_coords = coords
	grid = ground
	resolution = grid.chunk_resolution
	cell_size = grid.cell_size
	chunk_size = cell_size * float(resolution)
	first_vertex = grid.first_vertex(square)
	corner = square * resolution
	world_origin = Vector3(grid.origin.x + float(corner.x) * cell_size, 0.0, grid.origin.y + float(corner.y) * cell_size)


# =============================================================================
# THE STAGES
# =============================================================================

## Go on with a chunk among others (chunk coordinates -> TerrainChunk) until it
## has reached a stage, or until this time (Time.get_ticks_usec). True when it is
## there. The shapes of the chunks round it are worked out on the way, where
## its cliffs need them.
static func work_on(chunks: Dictionary, coords: Vector2i, wanted: int, classifier: SurfaceClassifier, until_usec: int) -> bool:
	var chunk: TerrainChunk = chunks.get(coords)
	if chunk == null or chunk.stage >= wanted:
		return true
	if not chunk.read_shape(until_usec):
		return false
	if wanted >= Stage.SURFACES and not chunk.read_surfaces(classifier, until_usec):
		return false
	if wanted < Stage.ALL:
		return true
	var around: Array[TerrainChunk] = []
	var reach := ceili(CLIFF_REACH / chunk.chunk_size)
	for z in range(coords.y - reach, coords.y + reach + 1):
		for x in range(coords.x - reach, coords.x + reach + 1):
			var near: TerrainChunk = chunks.get(Vector2i(x, z))
			if near == null:
				continue
			if not near.read_shape(until_usec):
				return false
			around.append(near)
	return chunk.measure_cliffs(around, until_usec)


## The ground has changed: what goes beyond a stage has to be worked out again
func go_back_to(earlier: int) -> void:
	_lowest_and_highest = Vector2.INF
	if stage > earlier or (stage == earlier and _row > 0) or _field != null:
		stage = mini(stage, earlier)
		_field = null
		_row = 0


## Slopes, bends and cliffs, until this time (Time.get_ticks_usec). True when
## the shape of the whole chunk is known.
func read_shape(until_usec: int) -> bool:
	if stage >= Stage.SHAPE:
		return true
	if _row == 0:
		gradients.resize(resolution * resolution)
		curvatures.resize(resolution * resolution)
		cliffs.clear()
		ropes.clear()
	while _row < resolution:
		_read_shape_of(_row, 0, resolution)
		_row += 1
		if _row < resolution and Time.get_ticks_usec() >= until_usec:
			return false
	_row = 0
	stage = Stage.SHAPE
	return true


## The shape of part of a row. What is a cliff there or needs a rope is added to
## the lists.
func _read_shape_of(z: int, from: int, to: int) -> void:
	var heights := grid.heights
	var slopes := gradients
	var bends := curvatures
	var row := first_vertex + z * grid.width
	var at_top := corner.y + z == 0
	var at_bottom := corner.y + z == grid.depth - 1
	var per_metre := 0.5 / cell_size
	var per_square := 0.5 / (cell_size * cell_size)
	var cliff := _squared_rise(GameEnums.SLOPE_THRESHOLDS.cliff_min)
	var rope := _squared_rise(GameEnums.SLOPE_THRESHOLDS.rappel_min)
	for x in range(from, to):
		var i := row + x
		var gradient: Vector2
		var height := heights[i]
		if (x == 0 and corner.x == 0) or (x == resolution - 1 and corner.x + x == grid.width - 1) or at_top or at_bottom:
			# The edge of the mountain
			gradient = grid.gradient(i)
			bends[z * resolution + x] = grid.curvature(i)
		else:
			var east := heights[i + 1]
			var west := heights[i - 1]
			var south := heights[i + grid.width]
			var north := heights[i - grid.width]
			gradient = Vector2(east - west, south - north) * per_metre
			bends[z * resolution + x] = (east + west + south + north - 4.0 * height) * per_square
		slopes[z * resolution + x] = gradient
		var rise := gradient.length_squared()
		if rise >= rope:
			ropes.append(i)
			if rise >= cliff:
				cliffs.append(i)


static func _squared_rise(degrees: float) -> float:
	var rise := tan(deg_to_rad(degrees))
	return rise * rise


## What lies on the ground, into grid.surfaces, until this time. True when all
## of it is known.
func read_surfaces(classifier: SurfaceClassifier, until_usec: int) -> bool:
	if stage >= Stage.SURFACES:
		return true
	while _row < resolution:
		read_surfaces_of(classifier, _row, 0, resolution)
		_row += 1
		if _row < resolution and Time.get_ticks_usec() >= until_usec:
			return false
	_row = 0
	stage = Stage.SURFACES
	return true


## The surfaces of part of a row
func read_surfaces_of(classifier: SurfaceClassifier, z: int, from: int, to: int) -> void:
	var vertex := first_vertex + z * grid.width + from
	classifier.read_surfaces(vertex, 1, to - from, gradients, curvatures, z * resolution + from, grid.surfaces, vertex)


## Distances to the nearest cliff, and the places to come to rest, until this
## time. around: this chunk and those round it, their shapes known. True when
## the chunk is finished.
func measure_cliffs(around: Array[TerrainChunk], until_usec: int) -> bool:
	if stage >= Stage.ALL:
		return true
	if _field == null:
		_look_for_cliffs(around)
	if not _field.step(until_usec):
		return false
	while _row < resolution:
		_measure_row(_row)
		_row += 1
		if _row < resolution and Time.get_ticks_usec() >= until_usec:
			return false
	_row = 0
	_field = null
	stage = Stage.ALL
	return true


## Put the cliffs within reach into a field that takes in this chunk and all of
## them, and no more
func _look_for_cliffs(around: Array[TerrainChunk]) -> void:
	var own := Rect2i(corner, Vector2i.ONE * resolution)
	var reach := own.grow(floori(CLIFF_REACH / cell_size))
	var found := PackedInt32Array()
	_window = own
	for near in around:
		for cliff in near.cliffs:
			var at := Vector2i(cliff % grid.width, cliff / grid.width)
			if reach.has_point(at):
				found.append(cliff)
				_window = _window.merge(Rect2i(at, Vector2i.ONE))
	_field = CliffDistanceField.new()
	_field.begin(_window.size.x, _window.size.y)
	for cliff in found:
		_field.add_cliff(cliff % grid.width - _window.position.x, cliff / grid.width - _window.position.y)
	cliff_distances.resize(resolution * resolution)
	nearest_cliffs.resize(resolution * resolution)
	exits.clear()
	exit_rows.clear()
	exit_rows.append(0)
	_row = 0


func _measure_row(z: int) -> void:
	var j := z * resolution
	if _field.has_cliffs():
		var from := corner - _window.position + Vector2i(0, z)
		for x in range(resolution):
			var nearest := _field.nearest_to(from.x + x, from.y)
			nearest_cliffs[j + x] = (_window.position.y + nearest / _window.size.x) * grid.width + _window.position.x + nearest % _window.size.x
		_measure_distances(z, 0, resolution)
	else:
		for k in range(j, j + resolution):
			nearest_cliffs[k] = -1
			cliff_distances[k] = NO_CLIFF_DISTANCE
	_list_exits(z)


## Metres from the vertices in part of a row to their nearest cliffs
func _measure_distances(z: int, from: int, to: int) -> void:
	var heights := grid.heights
	var j := z * resolution + from
	var i := first_vertex + z * grid.width + from
	for x in range(from, to):
		var cliff := nearest_cliffs[j]
		if cliff >= 0:
			cliff_distances[j] = Vector3(
				float(cliff % grid.width - corner.x - x) * cell_size,
				heights[cliff] - heights[i],
				float(cliff / grid.width - corner.y - z) * cell_size
			).length()
		i += 1
		j += 1


## Add the places to come to rest in a row, the next one from the north, to the
## list
func _list_exits(z: int) -> void:
	var gentle := _squared_rise(GameEnums.SLOPE_THRESHOLDS.slide_min)
	var row := first_vertex + z * grid.width
	for x in range(resolution):
		var j := z * resolution + x
		if cliff_distances[j] > EXIT_CLEARANCE and curvatures[j] < EXIT_CURVATURE and gradients[j].length_squared() < gentle:
			exits.append(row + x)
	exit_rows.append(exits.size())


## Heights have changed in part of a finished chunk, but no cliff has: the
## nearest cliff of each vertex is the one from before
func measure_again(area: Rect2i) -> void:
	area = area.intersection(Rect2i(0, 0, resolution, resolution))
	for z in range(area.position.y, area.end.y):
		_measure_distances(z, area.position.x, area.end.x)
	exits.clear()
	exit_rows.clear()
	exit_rows.append(0)
	for z in range(resolution):
		_list_exits(z)


## Is a vertex a place to come to rest, and how good (0-1)? Below zero: it is not
func exit_quality(vertex: int) -> float:
	var place := place_of(vertex)
	var away := cliff_distances[place]
	if not (away > EXIT_CLEARANCE and curvatures[place] < EXIT_CURVATURE):
		return -1.0
	var rise := gradients[place].length_squared()
	if rise >= _squared_rise(GameEnums.SLOPE_THRESHOLDS.slide_min):
		return -1.0
	return _rest_quality(rise, away)


## How flat, and how far from danger (0-1)
static func _rest_quality(squared_rise: float, cliff_distance: float) -> float:
	return (1.0 - rad_to_deg(atan(sqrt(squared_rise))) / GameEnums.SLOPE_THRESHOLDS.slide_min) * clampf(cliff_distance / CLIFF_REACH, 0.0, 1.0)


## The nearest of the places to come to rest, if one is nearer than the root of
## this square (metres): its vertex, or -1, and the square of its distance.
func nearest_exit(to: Vector3, within_squared: float) -> Vector2:
	var found := Vector2(-1.0, within_squared)
	if exits.is_empty():
		return found
	var heights := grid.heights
	var best := within_squared
	var row := clampi(roundi((to.z - world_origin.z) / cell_size), 0, resolution - 1)
	# From that row to the north, then from the next one to the south, each until
	# no nearer one can follow
	for way: int in [-1, 1]:
		var z := row if way < 0 else row + 1
		while z >= 0 and z < resolution:
			var aside := world_origin.z + float(z) * cell_size - to.z
			if aside * aside >= best:
				break
			var west := world_origin.x - float(first_vertex + z * grid.width) * cell_size - to.x
			for k in range(exit_rows[z], exit_rows[z + 1]):
				var vertex := exits[k]
				var across := west + float(vertex) * cell_size
				var up := heights[vertex] - to.y
				var squared := across * across + up * up + aside * aside
				if squared < best:
					best = squared
					found = Vector2(float(vertex), squared)
			z += way
	return found


## Add the places to come to rest within radius of a point to a list: x, y and z,
## and how good each is (exit_quality)
func list_exits_near(to: Vector3, radius: float, into: Array[Vector4]) -> void:
	if exits.is_empty():
		return
	var heights := grid.heights
	var top := maxi(ceili((to.z - radius - world_origin.z) / cell_size), 0)
	var bottom := mini(floori((to.z + radius - world_origin.z) / cell_size), resolution - 1)
	for z in range(top, bottom + 1):
		var row := first_vertex + z * grid.width
		var south := world_origin.z + float(z) * cell_size
		var aside := (south - to.z) * (south - to.z)
		for k in range(exit_rows[z], exit_rows[z + 1]):
			var vertex := exits[k]
			var east := world_origin.x + float(vertex - row) * cell_size
			var height := heights[vertex]
			if (east - to.x) * (east - to.x) + (height - to.y) * (height - to.y) + aside > radius * radius:
				continue
			var place := z * resolution + vertex - row
			into.append(Vector4(east, height, south, _rest_quality(gradients[place].length_squared(), cliff_distances[place])))


## Heights have changed in part of the chunk (columns and rows of its own): work
## its shape out anew there. True when a cliff is there now or was.
func read_shape_again(area: Rect2i) -> bool:
	_lowest_and_highest = Vector2.INF
	area = area.intersection(Rect2i(0, 0, resolution, resolution))
	if stage < Stage.SHAPE or not area.has_area():
		return false
	var before := cliffs.size()
	_leave_out(cliffs, area)
	_leave_out(ropes, area)
	var had_cliffs := cliffs.size() < before
	before = cliffs.size()
	for z in range(area.position.y, area.end.y):
		_read_shape_of(z, area.position.x, area.end.x)
	var has_cliffs := cliffs.size() > before
	cliffs.sort()
	ropes.sort()
	return had_cliffs or has_cliffs


## Take the vertices of an area off a list
func _leave_out(listed: PackedInt32Array, area: Rect2i) -> void:
	var kept := 0
	for vertex in listed:
		if not area.has_point(Vector2i(vertex % grid.width, vertex / grid.width) - corner):
			listed[kept] = vertex
			kept += 1
	listed.resize(kept)


# =============================================================================
# QUERIES
# =============================================================================

## Place of a vertex of this chunk in the packed arrays
func place_of(vertex: int) -> int:
	return (vertex / grid.width - corner.y) * resolution + vertex % grid.width - corner.x


## How far a point is from this chunk's ground, seen from above (0 over it)
func distance_from_above(world_pos: Vector3) -> float:
	return Vector2(
		maxf(maxf(world_origin.x - world_pos.x, world_pos.x - world_origin.x - chunk_size), 0.0),
		maxf(maxf(world_origin.z - world_pos.z, world_pos.z - world_origin.z - chunk_size), 0.0)
	).length()


## (asked for now and then only, so it is measured when it is asked for)
func _range() -> Vector2:
	if _lowest_and_highest == Vector2.INF:
		var lowest := INF
		var highest := -INF
		for z in range(resolution):
			var row := first_vertex + z * grid.width
			for height in grid.heights.slice(row, row + resolution):
				lowest = minf(lowest, height)
				highest = maxf(highest, height)
		_lowest_and_highest = Vector2(lowest, highest)
	return _lowest_and_highest


# =============================================================================
# TEMPORARY: until the other parts of the game read the grid
# =============================================================================
# The meshes, the scatter, the maps and some tests still ask a chunk for its
# heights and cells. Nothing of this is kept: a chunk's cells are made anew each
# time they are asked for. To be deleted with the last of those readers.

var service: Object = null

var heightmap: PackedFloat32Array:
	get:
		var own := PackedFloat32Array()
		for z in range(resolution):
			var row := first_vertex + z * grid.width
			own.append_array(grid.heights.slice(row, row + resolution))
		return own

## [x][z]
var cells: Array[Array]:
	get:
		return service.call("cells_of_chunk", self)

var cliff_cells: Array[Vector2i]:
	get:
		service.call("ensure_analysed", chunk_coords)
		return _as_places(cliffs)
var exit_zone_cells: Array[Vector2i]:
	get:
		service.call("ensure_analysed", chunk_coords)
		return _as_places(exits)
var rope_required_cells: Array[Vector2i]:
	get:
		service.call("ensure_analysed", chunk_coords)
		return _as_places(ropes)


func _as_places(vertices: PackedInt32Array) -> Array[Vector2i]:
	var places: Array[Vector2i] = []
	for vertex in vertices:
		places.append(Vector2i(vertex % grid.width, vertex / grid.width) - corner)
	return places


func get_cell(place: Vector2i) -> TerrainCell:
	return service.call("get_grid_cell", chunk_coords, place.x, place.y)


func get_cell_at_world(world_pos: Vector3) -> TerrainCell:
	return service.call("get_cell_at", world_pos) if distance_from_above(world_pos) == 0.0 else null
