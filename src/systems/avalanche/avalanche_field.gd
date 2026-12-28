class_name AvalancheField
extends RefCounted
## Where today's snowpack is unstable: the day's avalanche problems laid
## over the terrain on a 4 m grid.
##
## A slope can release when it is steep enough (from about 30 deg, most often
## 35-45 deg; much steeper slopes sluff often and hold less), lies on an
## aspect and at an elevation the problem lives on, is snow (not rock, scree
## or bare glacier ice) and is not anchored by dense forest. Convex rolls,
## where the slab is in tension, are more sensitive. The snowpack also varies
## from place to place (a noise field): two slopes that look the same rarely
## are.
##
## Dry problems are fixed for the day. Wet problems are stored apart and
## scaled by the sun and the air temperature while the day runs
## (AvalancheSystem). pack holds the slab problems without the steepness
## term: a collapsing weak layer ("whumpf") is felt on gentle ground too.
##
## The mountain is large, and one only ever stands in one place: the field is
## worked out a square of 64 m at a time, what lies round the climber first
## (go_on). Whoever asks about a cell somewhere else has its square worked out
## there and then (know). Snow that has slid is gone: it does not slide again.

# =============================================================================
# CONSTANTS
# =============================================================================

const STEP := 4.0
## No release below this, nor above the upper limit (degrees)
const MIN_RELEASE_SLOPE := 28.0
const MAX_RELEASE_SLOPE := 62.0
## Start zones counted for natural releases
const START_ZONE_SLOPE := 30.0
const START_ZONE_INSTABILITY := 0.12
## Glacier steeper than this sheds serac falls
const ICEFALL_SLOPE := 32.0
const NO_PROBLEM := 255
## Cells along each side of a square that is worked out in one go
const TILE := 16
## The mountain goes on beyond the map, but the snow stops there
## (AvalancheFlow.EDGE_APRON): this close to the edge nothing starts (metres)
const EDGE_MARGIN := 24.0
## So many trees round a cell (ForestMap.trees_round) are dense forest
const ANCHORING_TREES := 5.0

# =============================================================================
# DATA
# =============================================================================

var conditions: AvalancheConditions = null
var grid_min: Vector2 = Vector2.ZERO
var width: int = 0
var height: int = 0

var slope: PackedFloat32Array = PackedFloat32Array()
var elevation: PackedFloat32Array = PackedFloat32Array()
var downhill: PackedVector2Array = PackedVector2Array()
var aspect: PackedByteArray = PackedByteArray()
var snow: PackedByteArray = PackedByteArray()
var forest: PackedFloat32Array = PackedFloat32Array()

## Instability (0-1) from the dry problems, and the wet problems before warmth
var dry: PackedFloat32Array = PackedFloat32Array()
var wet: PackedFloat32Array = PackedFloat32Array()
var dry_problem: PackedByteArray = PackedByteArray()
var wet_problem: PackedByteArray = PackedByteArray()
## Slab problems on any snow, without the steepness term (collapses, cracks)
var pack: PackedFloat32Array = PackedFloat32Array()
var pack_problem: PackedByteArray = PackedByteArray()

## Steep, unstable cells (natural releases start here) and icefall cells, of
## the squares that are known
var start_cells: PackedInt32Array = PackedInt32Array()
var icefall_cells: PackedInt32Array = PackedInt32Array()

## The squares: how many, which are known (their cells are all there), where in
## the two lists above their cells stand, and the sum of the squared instability
## of their start cells, dry and wet
var tiles_across: int = 0
var tiles_down: int = 0
var _known: PackedByteArray = PackedByteArray()
var _starts_from: PackedInt32Array = PackedInt32Array()
var _starts_to: PackedInt32Array = PackedInt32Array()
var _ice_from: PackedInt32Array = PackedInt32Array()
var _ice_to: PackedInt32Array = PackedInt32Array()
var _dry_sum: PackedFloat32Array = PackedFloat32Array()
var _wet_sum: PackedFloat32Array = PackedFloat32Array()

var _terrain: TerrainService = null
var _forest: ForestMap = null
var _noise := FastNoiseLite.new()
## Vertices of the terrain grid from one cell to the next
var _stride: int = 2
## The square that is being worked out, and its next row
var _tile: int = -1
var _row: int = 0
## One row of it, as SurfaceClassifier.read_surfaces wants it
var _gradients: PackedVector2Array = PackedVector2Array()
var _bends: PackedFloat32Array = PackedFloat32Array()
var _surfaces: PackedByteArray = PackedByteArray()


# =============================================================================
# BUILDING
# =============================================================================

## The field of a mountain on a day, with nothing worked out yet
static func begin(terrain: TerrainService, today: AvalancheConditions) -> AvalancheField:
	var field := AvalancheField.new()
	field._begin(terrain, today)
	return field


## The field of a whole mountain in one piece: for tests and tools
static func build(terrain: TerrainService, today: AvalancheConditions) -> AvalancheField:
	var field := begin(terrain, today)
	for tile in range(field._known.size()):
		field._finish_tile(tile)
	return field


func _begin(terrain: TerrainService, today: AvalancheConditions) -> void:
	_terrain = terrain
	conditions = today
	var ground := terrain.grid
	var extent := ground.extent()
	grid_min = ground.origin
	width = int(extent.x / STEP + 0.001)
	height = int(extent.y / STEP + 0.001)
	_stride = maxi(1, roundi(STEP / ground.cell_size))
	var count := width * height
	slope.resize(count)
	elevation.resize(count)
	forest.resize(count)
	dry.resize(count)
	wet.resize(count)
	pack.resize(count)
	downhill.resize(count)
	aspect.resize(count)
	snow.resize(count)
	dry_problem.resize(count)
	wet_problem.resize(count)
	pack_problem.resize(count)
	dry_problem.fill(NO_PROBLEM)
	wet_problem.fill(NO_PROBLEM)
	pack_problem.fill(NO_PROBLEM)
	tiles_across = ceili(float(width) / float(TILE))
	tiles_down = ceili(float(height) / float(TILE))
	var tiles := tiles_across * tiles_down
	_known.resize(tiles)
	_starts_from.resize(tiles)
	_starts_to.resize(tiles)
	_ice_from.resize(tiles)
	_ice_to.resize(tiles)
	_dry_sum.resize(tiles)
	_wet_sum.resize(tiles)
	_gradients.resize(TILE)
	_bends.resize(TILE)
	_surfaces.resize(TILE)
	_forest = ForestMap.of(terrain)
	_noise.seed = today.seed if today != null else 0
	_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_noise.frequency = 1.0 / 45.0
	_noise.fractal_octaves = 2


## Work out squares within reach of a place, the nearest first, until this time
## (Time.get_ticks_usec). True when all of them are known.
func go_on(place: Vector2, reach: float, until_usec: int) -> bool:
	while true:
		if _tile < 0:
			_tile = _next_tile(place, reach)
			_row = 0
			if _tile < 0:
				return true
		_read_next_row()
		if Time.get_ticks_usec() >= until_usec:
			return false
	return true


func _read_next_row() -> void:
	_read_row(_tile, _row)
	_row += 1
	if _row >= TILE:
		_close_tile(_tile)
		_tile = -1


## See to it that a cell is known
func know(i: int) -> void:
	var tile := _tile_of(i)
	if _known[tile] == 0:
		_finish_tile(tile)


## See to it that all cells within a radius of a place are known, now or until this
## time (Time.get_ticks_usec). True when they are.
func know_round(place: Vector2, radius: float, until_usec: int = TerrainDetail.NEVER) -> bool:
	var tiles := _tiles_round(place, radius)
	for z in range(tiles.position.y, tiles.end.y):
		for x in range(tiles.position.x, tiles.end.x):
			var tile := z * tiles_across + x
			while _known[tile] == 0:
				if _tile != tile:
					_tile = tile
					_row = 0
				_read_next_row()
				if Time.get_ticks_usec() >= until_usec:
					return false
	return true


## Snow that slid off these cells is not there any more
func has_slid(cells: PackedInt32Array) -> void:
	for i in cells:
		know(i)
		dry[i] = 0.0
		wet[i] = 0.0
		pack[i] = 0.0


func _tile_of(i: int) -> int:
	return (i / width) / TILE * tiles_across + (i % width) / TILE


func _tiles_round(place: Vector2, radius: float) -> Rect2i:
	var side := STEP * float(TILE)
	var from := Vector2i(((place - Vector2(radius, radius) - grid_min) / side).floor())
	var to := Vector2i(((place + Vector2(radius, radius) - grid_min) / side).floor()) + Vector2i.ONE
	return Rect2i(from, to - from).intersection(Rect2i(0, 0, tiles_across, tiles_down))


func _middle_of(tile: int) -> Vector2:
	return grid_min + (Vector2(float(tile % tiles_across), float(tile / tiles_across)) + Vector2(0.5, 0.5)) * STEP * float(TILE)


func _is_by_the_edge(gx: int, gz: int) -> bool:
	var margin := int(EDGE_MARGIN / STEP)
	return gx < margin or gz < margin or gx >= width - margin or gz >= height - margin


func _next_tile(place: Vector2, reach: float) -> int:
	var best := -1
	var nearest := reach * reach
	var tiles := _tiles_round(place, reach)
	for z in range(tiles.position.y, tiles.end.y):
		for x in range(tiles.position.x, tiles.end.x):
			var tile := z * tiles_across + x
			if _known[tile] != 0:
				continue
			var away := _middle_of(tile).distance_squared_to(place)
			if away < nearest:
				nearest = away
				best = tile
	return best


func _finish_tile(tile: int) -> void:
	var from := 0
	if tile == _tile:
		from = _row
		_tile = -1
	for row in range(from, TILE):
		_read_row(tile, row)
	_close_tile(tile)


## Slope, snow and problems of one row of a square
func _read_row(tile: int, row: int) -> void:
	var gz := (tile / tiles_across) * TILE + row
	var from := (tile % tiles_across) * TILE
	var count := mini(TILE, width - from)
	if gz >= height or count <= 0:
		return
	var ground := _terrain.grid
	var first := gz * _stride * ground.width + from * _stride
	if not ground.has_square(ground.square_of(first)):
		return
	for k in range(count):
		var vertex := first + k * _stride
		_gradients[k] = ground.gradient(vertex)
		_bends[k] = ground.curvature(vertex)
	_terrain.surface_classifier.read_surfaces(first, _stride, count, _gradients, _bends, 0, _surfaces, 0)
	for k in range(count):
		var i := gz * width + from + k
		var vertex := first + k * _stride
		var gradient := _gradients[k]
		var angle := rad_to_deg(atan(gradient.length()))
		slope[i] = angle
		elevation[i] = ground.heights[vertex]
		downhill[i] = -gradient.normalized()
		if gradient.length_squared() > 0.000001:
			aspect[i] = AvalancheConditions.aspect_of(downhill[i])
		var surface := _surfaces[k]
		var is_snow := TractionModel.is_snow(surface) and surface != GameEnums.SurfaceType.ICE
		snow[i] = 1 if is_snow else 0
		forest[i] = clampf(_forest.trees_round(from + k, gz) / ANCHORING_TREES, 0.0, 1.0)
		if is_snow and conditions != null and not _is_by_the_edge(from + k, gz) and not ground.beds.has(vertex):
			_rate_cell(i, _bends[k])


## A square is all there: list what can start in it
func _close_tile(tile: int) -> void:
	var from := Vector2i(tile % tiles_across, tile / tiles_across) * TILE
	_starts_from[tile] = start_cells.size()
	_ice_from[tile] = icefall_cells.size()
	var glacier := _terrain.glacier != null
	var dry_sum := 0.0
	var wet_sum := 0.0
	for gz in range(from.y, mini(from.y + TILE, height)):
		for i in range(gz * width + from.x, gz * width + mini(from.x + TILE, width)):
			if glacier and slope[i] > ICEFALL_SLOPE and not _is_by_the_edge(i % width, gz) and _terrain.surface_classifier.is_glacier((gz * _terrain.grid.width + i % width) * _stride):
				icefall_cells.append(i)
			if slope[i] >= START_ZONE_SLOPE and maxf(dry[i], wet[i]) >= START_ZONE_INSTABILITY:
				start_cells.append(i)
				dry_sum += dry[i] * dry[i]
				wet_sum += wet[i] * wet[i]
	_starts_to[tile] = start_cells.size()
	_ice_to[tile] = icefall_cells.size()
	_dry_sum[tile] = dry_sum
	_wet_sum[tile] = wet_sum
	_known[tile] = 1


func _rate_cell(i: int, bend: float) -> void:
	var p := world_of(i)
	var band := conditions.band_of(elevation[i])
	var sector: int = aspect[i]
	var angle := slope[i]
	# Spatial variability: the same-looking slope is not the same snowpack
	var variability := 1.0 + 0.45 * _noise.get_noise_2d(p.x, p.y)
	# Convex rolls hold the slab in tension; dense forest anchors it
	var shape := 1.0 + clampf(-bend * 8.0, -0.15, 0.3)
	var anchored := 1.0 - 0.85 * forest[i]
	var best_dry := 0.0
	var best_wet := 0.0
	var best_pack := 0.0
	for k in range(conditions.problems.size()):
		var problem: AvalancheConditions.AvalancheProblem = conditions.problems[k]
		if not problem.covers(sector, band):
			continue
		var steep := steepness_factor(angle, problem.type)
		var value := problem.likelihood * steep * variability * shape * anchored
		if problem.is_wet():
			if value > best_wet:
				best_wet = value
				wet_problem[i] = k
		elif value > best_dry:
			best_dry = value
			dry_problem[i] = k
		if problem.is_slab() and not problem.is_wet():
			var slab := problem.likelihood * variability * anchored
			if slab > best_pack:
				best_pack = slab
				pack_problem[i] = k
	dry[i] = clampf(best_dry, 0.0, 1.0)
	wet[i] = clampf(best_wet, 0.0, 1.0)
	pack[i] = clampf(best_pack, 0.0, 1.0)


## How readily a slope of this angle releases (0-1) for a kind of problem
static func steepness_factor(angle: float, problem_type: int = AvalancheConditions.ProblemType.STORM_SLAB) -> float:
	if angle < MIN_RELEASE_SLOPE or angle > MAX_RELEASE_SLOPE:
		return 0.0
	match problem_type:
		AvalancheConditions.ProblemType.LOOSE_DRY:
			# Cold loose snow runs off the steepest slopes
			return smoothstep(36.0, 42.0, angle) * (1.0 - smoothstep(55.0, MAX_RELEASE_SLOPE, angle))
		AvalancheConditions.ProblemType.WET_LOOSE, AvalancheConditions.ProblemType.WET_SLAB:
			# Wet snow moves on lower angles
			return smoothstep(MIN_RELEASE_SLOPE, 34.0, angle) * (1.0 - smoothstep(50.0, MAX_RELEASE_SLOPE, angle))
	if angle < 36.0:
		return smoothstep(MIN_RELEASE_SLOPE, 36.0, angle)
	if angle <= 45.0:
		return 1.0
	if angle <= 55.0:
		return lerpf(1.0, 0.45, (angle - 45.0) / 10.0)
	return lerpf(0.45, 0.0, (angle - 55.0) / (MAX_RELEASE_SLOPE - 55.0))


# =============================================================================
# QUERIES
# =============================================================================

func world_of(i: int) -> Vector2:
	return grid_min + Vector2(float(i % width), float(i / width)) * STEP


func index_of(p: Vector2) -> int:
	var gx := clampi(int(round((p.x - grid_min.x) / STEP)), 0, width - 1)
	var gz := clampi(int(round((p.y - grid_min.y) / STEP)), 0, height - 1)
	return gz * width + gx


func contains(p: Vector2) -> bool:
	var fx := (p.x - grid_min.x) / STEP
	var fz := (p.y - grid_min.y) / STEP
	return fx >= -0.5 and fz >= -0.5 and fx <= float(width) - 0.5 and fz <= float(height) - 0.5


## Instability of a cell now; wet_activity (0-1.5) scales the wet problems
func instability(i: int, wet_activity: float) -> float:
	return clampf(maxf(dry[i], wet[i] * wet_activity), 0.0, 1.0)


## The problem driving a cell's instability now (null when stable)
func problem_now(i: int, wet_activity: float) -> AvalancheConditions.AvalancheProblem:
	if conditions == null:
		return null
	var k := int(dry_problem[i])
	if wet[i] * wet_activity > dry[i]:
		k = int(wet_problem[i])
	if k == NO_PROBLEM or k >= conditions.problems.size():
		return null
	return conditions.problems[k]


func pack_problem_at(i: int) -> AvalancheConditions.AvalancheProblem:
	var k := int(pack_problem[i])
	if conditions == null or k == NO_PROBLEM or k >= conditions.problems.size():
		return null
	return conditions.problems[k]


## No slab of this area reaches further from its trigger (metres)
static func slab_reach(target_area: float) -> float:
	return sqrt(target_area) * 1.25


## The slab that breaks around a trigger: cells spreading out from it, up
## to the crown and across the slope, over steep snow of the same problem,
## until the target area is reached or the slope runs out. Uphill spreads
## more easily than downhill (the crown forms above the trigger).
func slab_area(trigger: int, target_area: float, wet_activity: float) -> PackedInt32Array:
	var area := PackedInt32Array()
	if trigger < 0:
		return area
	var limit := slab_reach(target_area)
	know_round(world_of(trigger), limit)
	if snow[trigger] == 0:
		return area
	var trigger_value := maxf(instability(trigger, wet_activity), 0.05)
	var origin := world_of(trigger)
	var done := {}
	# The cells it can go on to, in the order they were come to, and how far from the
	# trigger they are
	var frontier: Array[int] = [trigger]
	var costs: Array[float] = [0.0]
	var cells_wanted := maxi(1, int(ceil(target_area / (STEP * STEP))))
	while not frontier.is_empty() and area.size() < cells_wanted:
		# The nearest next, of several the first
		var cost: float = costs.min()
		var best := costs.find(cost)
		var current := frontier[best]
		frontier.remove_at(best)
		costs.remove_at(best)
		done[current] = true
		area.append(current)
		var cx := current % width
		var cz := current / width
		for dz in range(-1, 2):
			for dx in range(-1, 2):
				if dx == 0 and dz == 0:
					continue
				var nx := cx + dx
				var nz := cz + dz
				if nx < 0 or nz < 0 or nx >= width or nz >= height:
					continue
				var n := nz * width + nx
				if done.has(n) or snow[n] == 0:
					continue
				if slope[n] < MIN_RELEASE_SLOPE - 2.0 or slope[n] > MAX_RELEASE_SLOPE:
					continue
				if instability(n, wet_activity) < 0.3 * trigger_value:
					continue
				if world_of(n).distance_to(origin) > limit:
					continue
				var step_length := STEP * (1.4142 if dx != 0 and dz != 0 else 1.0)
				var uphill := elevation[n] > elevation[current]
				var c := cost + step_length * (1.0 if uphill else 1.7)
				var at := frontier.find(n)
				if at < 0:
					frontier.append(n)
					costs.append(c)
				elif c < costs[at]:
					costs[at] = c
	return area


## Cells of an area whose uphill neighbour is outside it, or is no higher (the top
## of a hump): the crown
func crown_of(area: PackedInt32Array) -> PackedInt32Array:
	var inside := {}
	for i in area:
		inside[i] = true
	var crown := PackedInt32Array()
	for i in area:
		var up := -downhill[i]
		if up.length_squared() < 0.0001:
			continue
		var above := index_of(world_of(i) + up.normalized() * STEP)
		if not inside.has(above) or elevation[above] <= elevation[i]:
			crown.append(i)
	return crown


## Pick a start zone near a place, weighted like pick_start: first a square whose
## middle is within reach, then a cell in it (-1: nothing there can start)
func pick_start_near(rng: RandomNumberGenerator, wet_activity: float, place: Vector2, reach: float) -> int:
	var wetness := wet_activity * wet_activity
	var total := 0.0
	var tiles := PackedInt32Array()
	for tile in _known_round(place, reach):
		var weight := _dry_sum[tile] + _wet_sum[tile] * wetness
		if weight > 0.0:
			total += weight
			tiles.append(tile)
	if tiles.is_empty():
		return -1
	var pick := rng.randf() * total
	var chosen := tiles[tiles.size() - 1]
	for tile in tiles:
		pick -= _dry_sum[tile] + _wet_sum[tile] * wetness
		if pick <= 0.0:
			chosen = tile
			break
	return _pick_from(start_cells.slice(_starts_from[chosen], _starts_to[chosen]), rng, wet_activity)


## An icefall cell near a place, any of them (-1: there is none)
func pick_icefall_near(rng: RandomNumberGenerator, place: Vector2, reach: float) -> int:
	var tiles := _known_round(place, reach)
	var count := 0
	for tile in tiles:
		count += _ice_to[tile] - _ice_from[tile]
	if count == 0:
		return -1
	var pick := rng.randi() % count
	for tile in tiles:
		var here := _ice_to[tile] - _ice_from[tile]
		if pick < here:
			return icefall_cells[_ice_from[tile] + pick]
		pick -= here
	return -1


## The known squares whose middle is within reach of a place
func _known_round(place: Vector2, reach: float) -> PackedInt32Array:
	var found := PackedInt32Array()
	var tiles := _tiles_round(place, reach)
	for z in range(tiles.position.y, tiles.end.y):
		for x in range(tiles.position.x, tiles.end.x):
			var tile := z * tiles_across + x
			if _known[tile] != 0 and _middle_of(tile).distance_squared_to(place) <= reach * reach:
				found.append(tile)
	return found


## Pick a natural start zone anywhere it is known, weighted by instability squared
func pick_start(rng: RandomNumberGenerator, wet_activity: float) -> int:
	return _pick_from(start_cells, rng, wet_activity)


func _pick_from(cells: PackedInt32Array, rng: RandomNumberGenerator, wet_activity: float) -> int:
	var total := 0.0
	for i in cells:
		var v := instability(i, wet_activity)
		total += v * v
	if total <= 0.0:
		return -1
	var pick := rng.randf() * total
	for i in cells:
		var v := instability(i, wet_activity)
		pick -= v * v
		if pick <= 0.0:
			return i
	return cells[cells.size() - 1]

