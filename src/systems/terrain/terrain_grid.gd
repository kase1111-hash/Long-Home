class_name TerrainGrid
extends RefCounted
## The ground of a whole mountain as plain packed arrays: every height, and
## what decides the surface on it. It answers anywhere on the mountain at any
## time, whether or not the ground there is drawn in detail.
##
## A vertex has one index everywhere: z * width + x, x to the east and z to the
## south, cell_size metres apart. Vertices belong to squares of
## chunk_resolution a side (the terrain chunks). A mountain read from map files
## may lack some of them (has_square).

## The ground at one point (TerrainService.read_ground): made once by whoever
## asks thousands of times, and filled anew for each question
class Sample:
	## Vertex the answer is for
	var index: int = -1
	var height: float = 0.0
	## Metres up per metre east (x) and per metre south (y): points uphill
	var gradient: Vector2 = Vector2.ZERO
	## GameEnums.SurfaceType
	var surface: int = 0
	var on_glacier: bool = false

	func slope_degrees() -> float:
		return rad_to_deg(atan(gradient.length()))


## North-western corner (world xz)
var origin: Vector2 = Vector2.ZERO
var cell_size: float = 2.0
var chunk_resolution: int = 32
## Vertices along x and along z
var width: int = 0
var depth: int = 0
## Squares along x and along z
var squares: Vector2i = Vector2i.ZERO

var heights: PackedFloat32Array = PackedFloat32Array()
## Rock that the wind keeps clear, and loose stones: hundredths, rounded down
## but never to nothing (see hundredths)
var bareness: PackedByteArray = PackedByteArray()
var rubble: PackedByteArray = PackedByteArray()
## What the layout wants to lie there (ProceduralMountainGenerator.Cover)
var cover: PackedByteArray = PackedByteArray()
## GameEnums.SurfaceType at every vertex. Until the square it lies in has been
## analysed (TerrainService.is_analysed), a first reading from height and slope
var surfaces: PackedByteArray = PackedByteArray()
## What a map file says lies there: GameEnums.SurfaceType + 1, 0 where it says
## nothing. Empty without such a file
var painted: PackedByteArray = PackedByteArray()

## What has happened to the ground since it was made, vertex -> value, only
## where something has: metres of avalanche debris, beds a slab slid off, and
## edges cut out of snow, which are snow however steep they are
var debris: Dictionary = {}
var beds: Dictionary = {}
var cut_snow: Dictionary = {}

var lowest: float = 0.0
var highest: float = 0.0

## Squares without ground (1). Empty: all are there
var _missing: PackedByteArray = PackedByteArray()


## Make room for a mountain of so many chunks, its corner at origin
func resize(chunks: Vector2i, resolution: int, chunk_size: float, corner: Vector2) -> void:
	squares = chunks
	chunk_resolution = resolution
	cell_size = chunk_size / float(resolution)
	width = chunks.x * resolution
	depth = chunks.y * resolution
	origin = corner
	var count := width * depth
	heights.resize(count)
	heights.fill(0.0)
	bareness.resize(count)
	bareness.fill(0)
	rubble.resize(count)
	rubble.fill(0)
	cover.resize(count)
	cover.fill(0)
	surfaces.resize(count)
	surfaces.fill(0)
	painted.clear()
	debris.clear()
	beds.clear()
	cut_snow.clear()
	_missing.clear()


func is_empty() -> bool:
	return heights.is_empty()


## A share (0-1) as bareness and rubble keep it: a limit of whole hundredths
## parts the same vertices as before, and the least bit is still something
static func hundredths(share: float) -> int:
	return 0 if share <= 0.0 else clampi(int(share * 100.0), 1, 255)


## Is there ground in a square (counted from the north-western one)?
func has_square(square: Vector2i) -> bool:
	if square.x < 0 or square.y < 0 or square.x >= squares.x or square.y >= squares.y:
		return false
	return _missing.is_empty() or _missing[square.y * squares.x + square.x] == 0


## The square a vertex belongs to
func square_of(index: int) -> Vector2i:
	return Vector2i(index % width / chunk_resolution, index / width / chunk_resolution)


## North-western vertex of a square
func first_vertex(square: Vector2i) -> int:
	return (square.y * width + square.x) * chunk_resolution


## There is no ground in these squares. What lies beside one ends flat, as at
## the edge of the mountain: the missing square is as high as its neighbours'
## edges, so that slopes and meshes can be made of any vertex without asking
func leave_out(gone: Array[Vector2i]) -> void:
	_missing.clear()
	if gone.is_empty():
		return
	_missing.resize(squares.x * squares.y)
	for square in gone:
		_missing[square.y * squares.x + square.x] = 1
	var last := chunk_resolution - 1
	for square in gone:
		var corner := first_vertex(square)
		var north := has_square(square + Vector2i(0, -1))
		var south := has_square(square + Vector2i(0, 1))
		var west := has_square(square + Vector2i(-1, 0))
		var east := has_square(square + Vector2i(1, 0))
		for k in range(chunk_resolution):
			if north:
				heights[corner + k] = heights[corner + k - width]
			if south:
				heights[corner + last * width + k] = heights[corner + chunk_resolution * width + k]
		for k in range(chunk_resolution):
			if west:
				heights[corner + k * width] = heights[corner + k * width - 1]
			if east:
				heights[corner + k * width + last] = heights[corner + k * width + chunk_resolution]


## Size on the ground (metres, xz)
func extent() -> Vector2:
	return Vector2(width, depth) * cell_size


func contains(p: Vector3) -> bool:
	var fx := (p.x - origin.x) / cell_size
	var fz := (p.z - origin.y) / cell_size
	if fx < 0.0 or fz < 0.0 or fx >= float(width) or fz >= float(depth):
		return false
	return _missing.is_empty() or _missing[int(fz) / chunk_resolution * squares.x + int(fx) / chunk_resolution] == 0


## Height at a point, on the triangles that are drawn and walked on (each cell
## is split from its north-eastern to its south-western corner); 0 off the
## mountain
func height_at(p: Vector3) -> float:
	var fx := (p.x - origin.x) / cell_size
	var fz := (p.z - origin.y) / cell_size
	if fx < 0.0 or fz < 0.0 or fx >= float(width) or fz >= float(depth):
		return 0.0
	var x := int(fx)
	var z := int(fz)
	if not _missing.is_empty() and _missing[z / chunk_resolution * squares.x + x / chunk_resolution] != 0:
		return 0.0
	fx -= float(x)
	fz -= float(z)
	var i := z * width + x
	# The last row and column have no neighbour: flat to the edge
	var east := i + 1 if x < width - 1 else i
	var south := width if z < depth - 1 else 0
	var h10 := heights[east]
	var h01 := heights[i + south]
	if fx + fz <= 1.0:
		var h00 := heights[i]
		return h00 + (h10 - h00) * fx + (h01 - h00) * fz
	var h11 := heights[east + south]
	return h11 + (h01 - h11) * (1.0 - fx) + (h10 - h11) * (1.0 - fz)


## Vertex that speaks for a point: the nearest one in the point's own square
## (-1 off the mountain)
func index_at(p: Vector3) -> int:
	var fx := (p.x - origin.x) / cell_size
	var fz := (p.z - origin.y) / cell_size
	if fx < 0.0 or fz < 0.0 or fx >= float(width) or fz >= float(depth):
		return -1
	if not _missing.is_empty() and _missing[int(fz) / chunk_resolution * squares.x + int(fx) / chunk_resolution] != 0:
		return -1
	var x := mini(int(fx + 0.5), (int(fx) / chunk_resolution + 1) * chunk_resolution - 1)
	var z := mini(int(fz + 0.5), (int(fz) / chunk_resolution + 1) * chunk_resolution - 1)
	return z * width + x


## Where a vertex lies in the world
func position_of(index: int) -> Vector3:
	return Vector3(origin.x + float(index % width) * cell_size, heights[index], origin.y + float(index / width) * cell_size)


## Metres up per metre east (x) and per metre south (y) at a vertex
func gradient(index: int) -> Vector2:
	var x := index % width
	var z := index / width
	return Vector2(
		heights[index + 1 if x < width - 1 else index] - heights[index - 1 if x > 0 else index],
		heights[index + width if z < depth - 1 else index] - heights[index - width if z > 0 else index]
	) / (2.0 * cell_size)


## How the ground bends at a vertex: positive in a hollow, negative on a rise
func curvature(index: int) -> float:
	var x := index % width
	var z := index / width
	var sum := heights[index + 1 if x < width - 1 else index] + heights[index - 1 if x > 0 else index]
	sum += heights[index + width if z < depth - 1 else index] + heights[index - width if z > 0 else index]
	return (sum - 4.0 * heights[index]) * 0.5 / (cell_size * cell_size)


## Take the lowest and the highest place anew (after the heights have changed)
func measure_range() -> void:
	for z in range(depth):
		measure_row(z)


## The same a row at a time, from the northern one on
func measure_row(z: int) -> void:
	if z == 0:
		lowest = INF
		highest = -INF
	if _missing.is_empty():
		_widen_range(z * width, width)
		return
	for x in range(squares.x):
		if has_square(Vector2i(x, z / chunk_resolution)):
			_widen_range(z * width + x * chunk_resolution, chunk_resolution)


func _widen_range(from: int, count: int) -> void:
	var low := lowest
	var high := highest
	for height in heights.slice(from, from + count):
		if height < low:
			low = height
		if height > high:
			high = height
	lowest = low
	highest = high
