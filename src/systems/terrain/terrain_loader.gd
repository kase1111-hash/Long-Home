class_name TerrainLoader
extends RefCounted
## Makes the ground of a mountain ready, a slice at a time: from its map files,
## or from the ProceduralMountainGenerator when it has none. What it has made
## belongs to nobody until TerrainService takes it over, so that a loading that
## is given up leaves the mountain from before as it was.
##
## begin(), then step() until it says done. The results are the variables below.

# =============================================================================
# WHAT IS MADE
# =============================================================================

var mountain_id: String = ""

var grid: TerrainGrid = null
var overview: TerrainOverview = null
var classifier: SurfaceClassifier = null
## Chunk coordinates -> TerrainChunk: nothing worked out yet
var chunks: Dictionary = {}

## Chunk (0, 0)'s north-western corner (world xz), and the coordinates of the
## chunk in the north-western corner of the mountain
var chunk_origin: Vector2 = Vector2.ZERO
var first_chunk: Vector2i = Vector2i.ZERO

## On the ground
var start_position: Vector3 = Vector3.ZERO
var goal_position: Vector3 = Vector3.ZERO
var goal_radius: float = 15.0
var corridor: PackedVector3Array = PackedVector3Array()

## One of the two: what the generator made, or what the map files say
var result: ProceduralMountainGenerator.Result = null
var manifest: Dictionary = {}

# =============================================================================
# THE WORK
# =============================================================================

## The part of the mountain that is rock and scree, from the lowest point up,
## unless the generator says where the snow begins
const ROCK_FRACTION := 0.2

## So many rows of the overview are laid over the grid at a time
const SPREAD_ROWS := 8

## What is still to be done, first things first: each is called with a time
## (Time.get_ticks_usec) until which it may go on, and says whether it is done
var _steps: Array[Callable] = []
## How much of the time each takes, about
var _shares: Array[float] = []
var _done: float = 0.0
var _row: int = 0

var _maker: Object = null
var _mountain: MountainDatabase.MountainData = null
var _layout: Vector2i = Vector2i.ZERO
var _chunk_size: float = 64.0
var _resolution: int = 32


## Start on a mountain, in chunks of this size (layout: how many, ZERO = as many
## as the mountain asks for). files: where its map files would be. before: the
## classifier whose weather goes on.
func begin(id: String, layout: Vector2i, chunk_size: float, resolution: int, files: DEMLoader, before: SurfaceClassifier) -> void:
	mountain_id = id
	_chunk_size = chunk_size
	_resolution = resolution
	classifier = before.copy()
	_steps = [_lay_out, _measure, _look_over, _spread]
	_shares = [0.1, 0.02, 0.23, 0.05]

	if files.mountain_exists(id):
		grid = files.load_ground(id, chunk_size, resolution)
		if grid != null:
			manifest = files.load_mountain_manifest(id)
			chunk_origin = grid.origin
			return
		push_warning("[TerrainLoader] No usable DEM data for %s, using procedural terrain" % id)

	var mountain_db := ServiceLocator.get_service("MountainDatabase") as MountainDatabase
	if mountain_db != null:
		_mountain = mountain_db.get_mountain(id)
	if _mountain == null:
		print("[TerrainLoader] No mountain data for '%s', using default parameters" % id)
	_layout = layout
	if _layout == Vector2i.ZERO:
		_layout = _mountain.chunks if _mountain != null else MountainDatabase.DEFAULT_CHUNKS
	_steps.push_front(_generate)
	_shares.push_front(0.6)


## Go on until this time (Time.get_ticks_usec). True when the ground is ready.
func step(until_usec: int) -> bool:
	while not _steps.is_empty():
		if not _steps[0].call(until_usec):
			return false
		_steps.pop_front()
		_done += _shares.pop_front()
		_row = 0
		if Time.get_ticks_usec() >= until_usec and not _steps.is_empty():
			return false
	return true


## How far it has come (0-1)
func get_progress() -> float:
	if _steps.is_empty():
		return 1.0
	var part := 0.0
	if overview != null:
		part = overview.get_progress()
	elif grid != null and grid.depth > 0:
		part = float(_row) / float(grid.depth)
	elif _maker != null and _maker.has_method("get_progress"):
		part = _maker.call("get_progress")
	return minf(_done + _shares[0] * part, 1.0)


# =============================================================================
# THE STEPS
# =============================================================================

## The heights. In slices when the generator can, otherwise all at once.
func _generate(until_usec: int) -> bool:
	if _maker == null:
		_maker = ProceduralMountainGenerator.new()
		if _maker.has_method("begin") and _maker.has_method("step"):
			_maker.call("begin", mountain_id, _mountain, _layout, _chunk_size, _resolution)
		else:
			result = _maker.call("generate", mountain_id, _mountain, _layout, _chunk_size, _resolution)
			_maker = null
			return true
	while not _maker.call("step", maxf(float(until_usec - Time.get_ticks_usec()) / 1000.0, 1.0)):
		if Time.get_ticks_usec() >= until_usec:
			return false
	result = _maker.get("result")
	_maker = null
	return true


## One grid of all that the generator says about the ground
func _lay_out(until_usec: int) -> bool:
	if result == null:
		return true
	if grid == null:
		first_chunk = -(_layout / 2)
		grid = TerrainGrid.new()
		grid.resize(_layout, _resolution, _chunk_size, Vector2(first_chunk) * _chunk_size)
		# (The generator's last row and column belong to no chunk)
		grid.heights = _without_border(result.heights, PackedFloat32Array())
		if result.cover.size() == result.heights.size():
			grid.cover = _without_border(result.cover, PackedByteArray())
	while _row < grid.depth:
		for layer: String in ["bareness", "rubble"]:
			_lay_row(layer, _row)
		_row += 1
		if _row < grid.depth and Time.get_ticks_usec() >= until_usec:
			return false
	return true


func _without_border(samples: Variant, into: Variant) -> Variant:
	for z in range(grid.depth):
		into.append_array(samples.slice(z * result.grid_width, z * result.grid_width + grid.width))
	return into


## A row of shares, as hundredths. Most of a mountain has none of either: those
## parts are passed over.
func _lay_row(layer: String, z: int) -> void:
	var from: Variant = result.get(layer)
	if from.size() != result.heights.size():
		return
	var into: PackedByteArray = grid.get(layer)
	for square in range(grid.squares.x):
		var x := square * _resolution
		var shares: Variant = from.slice(z * result.grid_width + x, z * result.grid_width + x + _resolution)
		if shares.count(0) == _resolution:
			continue
		var i := z * grid.width + x
		for share: float in shares:
			if share > 0.0:
				into[i] = TerrainGrid.hundredths(share)
			i += 1


## Its lowest and its highest place
func _measure(until_usec: int) -> bool:
	while _row < grid.depth:
		grid.measure_row(_row)
		_row += 1
		if _row < grid.depth and Time.get_ticks_usec() >= until_usec:
			return false
	return true


## Where its snow begins, and the mountain seen from afar
func _look_over(until_usec: int) -> bool:
	if overview == null:
		classifier.configure_for_elevation_range(grid.lowest, grid.highest, ROCK_FRACTION)
		if result != null and not is_nan(result.snow_line_elevation):
			classifier.snow_line = result.snow_line_elevation
		var glacier: GlacierField = result.glacier if result != null else null
		classifier.set_ground(grid, glacier)
		overview = TerrainOverview.new()
		overview.classifier = classifier
		overview.begin(grid, glacier)
	return overview.go_on(until_usec)


## A first reading of all surfaces, the chunks, and the places that count
func _spread(until_usec: int) -> bool:
	while _row < overview.depth:
		overview.spread_surfaces(Rect2i(0, _row, overview.width, SPREAD_ROWS))
		_row += SPREAD_ROWS
		if Time.get_ticks_usec() >= until_usec:
			return false
	for z in range(grid.squares.y):
		for x in range(grid.squares.x):
			var square := Vector2i(x, z)
			if grid.has_square(square):
				chunks[first_chunk + square] = TerrainChunk.new(first_chunk + square, grid, square)
	if result != null:
		start_position = _on_ground(result.start_xz)
		goal_position = _on_ground(result.goal_xz)
		for point in result.corridor:
			corridor.append(_on_ground(point))
	else:
		_read_places()
	return true


## Start and base camp out of the map files; without them the highest and the
## lowest place
func _read_places() -> void:
	var top := 0
	var bottom := 0
	for node in range(overview.size()):
		if overview.heights[node] > overview.heights[top]:
			top = node
		if overview.heights[node] < overview.heights[bottom]:
			bottom = node
	start_position = overview.position_of(top)
	goal_position = overview.position_of(bottom)
	var starts: Array = manifest.get("start_positions", [])
	if not starts.is_empty():
		start_position = _on_ground(Vector2(starts[0].get("x", 0.0), starts[0].get("z", 0.0)))
	var exits: Array = manifest.get("exit_zones", [])
	if not exits.is_empty():
		goal_position = _on_ground(Vector2(exits[0].get("x", 0.0), exits[0].get("z", 0.0)))
		goal_radius = float(exits[0].get("radius", goal_radius))


func _on_ground(p: Vector2) -> Vector3:
	var at := Vector3(p.x, 0.0, p.y)
	at.y = grid.height_at(at)
	return at
