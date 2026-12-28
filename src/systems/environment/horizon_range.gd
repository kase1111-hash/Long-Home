class_name HorizonRange
extends Node3D
## Everything round the playable mountain: its own flanks running on beyond its
## rim, the valleys below them with their forests, meadows and a frozen lake, and
## the massifs of the range all round, in three depths with gaps between them.
##
## It is one landscape, laid out in rows of points round the mountain like the
## rings of a tree. The first row is the rim itself, vertex by vertex, so there
## is no gap and no step to see from inside; its first hundred metres are drawn
## with the terrain's own material (the "Flank" meshes, coarser ones where they
## are far from the camera), and what lies further out with
## horizon_ground.gdshader (the "Land" mesh). Conifers of the smallest kind stand
## on the flanks where the forest of the mountain goes on.
##
## A mountain is up to five times as long as it is wide. The rows close to it are
## as long; further out they are drawn round its middle line, like a rope laid
## round a ruler, and this line is what distances are measured from. The valleys
## beside it fall along with it, and so do the massifs.
##
## Built once for each mountain from seeded noise and a handful of peaks, always
## the same for the same mountain. Purely to look at: nothing here has a
## collider or casts a shadow. That is half a second of work and more: in a
## browser, which stands still meanwhile, it is done a slice at a time (start, step).

# =============================================================================
# CONSTANTS
# =============================================================================

const LAND_SHADER: Shader = preload("res://src/systems/environment/horizon_ground.gdshader")

## The landscape ends this far from the middle line (metres). It has melted into
## the sky a little before that. The camera sees 6 km: nearly all of it even from
## one end of the longest mountain, and what lies further hides behind the other.
## The massifs come down to the ground from PEAKS_END on
const OUTER_RADIUS := 3480.0
const MELT_FROM := 2950.0
const PEAKS_END := 3120.0
## The drone may hover so far beyond the rim and so high above the ground
## (metres)
const EYES_BEYOND := 50.0
const EYES_ABOVE := 150.0

## Rows of the flanks: metres from the rim, and how many rim vertices lie between
## two points of the row
const FLANK_ROWS: Array[float] = [0.0, 2.5, 6.0, 11.0, 18.0, 27.0, 38.0, 51.0, 66.0, 83.0, 102.0]
const FLANK_STRIDES: Array[int] = [1, 1, 2, 2, 2, 4, 4, 4, 4, 4]
## The land, whose first row is the last one of the flanks, has about so many
## points in each of its rows
const LAND_POINTS := 330
## The flanks are cut into pieces of at most so many rim vertices. Each has two
## meshes: the coarse one, of these rows only and with every so many rim vertices,
## is drawn when the camera is further than this from the middle of the piece
## (metres)
const PIECE := 320
const FAR_ROWS: Array[int] = [0, 4, 7, 10]
const FAR_STRIDE := 8
const FAR_FROM := 600.0

## The rows go round the corners of the mountain at first and are rounded off from
## here on (metres from the rim)
const ROUND_FROM := 60.0
const ROUND_AT := 330.0

## An apron hangs from the rim behind the edge of the terrain: the coarser
## meshes of the terrain cut the corners of the rim, and so does the coarse mesh
## of a flank (metres)
const APRON := 48.0

## The valley floor lies this far below the lowest playable ground. Beside a long
## mountain it rises with it, but only by this part: the valleys are deepest under
## the summit
const VALLEY_DEPTH := 330.0
const VALLEY_RISE := 0.65

## How steep the flanks fall (metres per metre): the faces, and the ridges that
## run out from the mountain to its neighbours
const FACE_FALL := 0.8
const RIDGE_FALL := 0.2

## The flanks are worked out as far as this from the rim (metres); by then the
## valley floor or a neighbour has met them
const FLANK_REACH := 1300.0

## How much gentler a massif is at its foot than below its summit
const PEAK_HOLLOW := 0.42

## Most trees on the flanks, and how far from the rim they stand (metres): they
## are too simple to be looked at from close by
const MAX_TREES := 900
const TREES_FROM := 40.0
const TREE_REACH := 420.0

## The fog is measured over this distance to tell how much of the land is to be
## seen (metres): about as far as the nearest massifs
const FADE_DISTANCE := 1200.0

## The lake: metres from the middle line to its middle, and half its length and
## width
const LAKE_AWAY := 1120.0
const LAKE_LENGTH := 330.0
const LAKE_WIDTH := 190.0

## Directions that count as close to each other or not (_apart) are measured this
## far from the middle line (metres): on a square mountain, about at its rim
const NEAR_LAP := 400.0
## In a lap round the mountain, the north-western corner is where it begins
## (radians, from east over south)
const LAP_START := -0.75 * PI
## The mountain's height along its middle line is kept for every so many metres
const LEVEL_STEP := 64.0

## A massif of the range
class Peak:
	var x := 0.0
	var z := 0.0
	var top := 0.0
	## The same place as seen from the middle line (_place_at): how far round the
	## mountain, and metres
	var lap := Vector2.ZERO
	var away := 0.0
	## Height of the valley floor there
	var ground := 0.0
	## Metres from its summit to its foot
	var reach := 500.0
	## Number of ridges, where the first one runs, and how far they bend
	var ridges := 3
	var turn := 0.0
	var bend := 0.0
	## Fall of the ridges and of the faces between them
	var ridge_fall := 0.6
	var face_fall := 1.1
	## The face a glacier flows down (radians; none below -10)
	var glacier := -20.0


# =============================================================================
# STATE
# =============================================================================

## Triangles drawn, where the trees stand, and the milliseconds the last build
## took
var triangle_count: int = 0
var tree_places: Array[Transform3D] = []
var build_ms: int = 0

## Meshes of the flanks (in the terrain's material: piece by piece, and the same
## pieces as they are seen from afar), of the land beyond, and the trees
var _flanks: Array[MeshInstance3D] = []
var _far_flanks: Array[MeshInstance3D] = []
var _land: MeshInstance3D
var _trees: Array[MultiMeshInstance3D] = []

var _land_material: ShaderMaterial
var _tree_material: ShaderMaterial

## The rim, once round, the first vertex again at the end: the edge of the
## terrain as it is drawn, with the ground's shares, traits and normals
var _rim: PackedVector3Array = PackedVector3Array()
var _rim_shares: PackedColorArray = PackedColorArray()
var _rim_traits: PackedVector2Array = PackedVector2Array()
var _rim_normals: PackedVector3Array = PackedVector3Array()
## How steeply the ground leaves the mountain there (metres per metre)
var _rim_slope: PackedFloat32Array = PackedFloat32Array()
## Where each side of the mountain begins in the rim (and the end of the last), and
## each piece of the flanks
var _corners: PackedInt32Array = PackedInt32Array()
var _cuts: PackedInt32Array = PackedInt32Array()
## Rim vertices between two points of the land's rows
var _land_stride := 4

## The landscape: rows of points one after another
var _points: PackedVector3Array = PackedVector3Array()
var _normals: PackedVector3Array = PackedVector3Array()
## First point of each row, its distance from the rim, and the rim vertices its
## points belong to
var _row_start: PackedInt32Array = PackedInt32Array()
var _row_away: PackedFloat32Array = PackedFloat32Array()
## The direction in which each point lies from the middle line, as a place on a
## lap drawn at a distance of 1 (for noise that is to run outwards)
var _rays: PackedVector2Array = PackedVector2Array()
var _row_slots: Array[PackedInt32Array] = []
## What the flanks are made of, as the terrain's material reads it
var _flank_shares: PackedColorArray = PackedColorArray()
var _flank_traits: PackedVector2Array = PackedVector2Array()
## By piece and kind: the triangles of its mesh, which stay the same whatever its
## heights
var _flank_indices: Dictionary = {}
## What the land is made of, as horizon_ground.gdshader reads it, one entry for
## each point from the last row of the flanks on
var _land_shares: PackedColorArray = PackedColorArray()

## The middle line runs through the middle of the mountain, along its longer side
## (unit vector, xz), by so much to either end. On a lap round it, its first long
## side begins after such a turn (radians)
var _middle := Vector3.ZERO
var _axis := Vector2.DOWN
var _half_line := 0.0
var _first_side := 0.75 * PI
## Half the width of the mountain, about, with its corners
var _mean_radius := 0.0
var _lowest := 0.0
var _highest := 0.0
## Height of the mountain's rim along the middle line (LEVEL_STEP), and of the
## highest ground on either side of it
var _levels: PackedFloat32Array = PackedFloat32Array()
var _tops: PackedFloat32Array = PackedFloat32Array()
## Where eyes can be (_place_eyes): the middles of boxes, and half their sizes
var _eyes: PackedVector3Array = PackedVector3Array()
var _eye_rooms: PackedVector3Array = PackedVector3Array()
var _treeline := 0.0
var _snow_line := 0.0
var _warmth := 0.5
var _seed := 0
## Where on a lap the valley opens, and the middle of the lake
var _down := Vector2.ZERO
var _lake := Vector2.ZERO
var _peaks: Array[Peak] = []
## Ridges that run out from the mountain: where on a lap, and how marked
var _ridges: Array[Vector2] = []
var _ridge_marks: PackedFloat32Array = PackedFloat32Array()

## The terrain it was built for (TerrainService.load_serial)
var _built_serial: int = -1

## What is still to be done of the build under way: each step does one part of its
## work, is told which, and says whether that was the last of it
var _steps: Array[Callable] = []
var _part: int = 0
var _build_usec: int = 0
## The rim smoothed over a few and over many vertices, how it slopes, and how
## steeply the flank below falls in the end (while the flanks are being shaped)
var _near_rim: PackedFloat32Array = PackedFloat32Array()
var _broad_rim: PackedFloat32Array = PackedFloat32Array()
var _broad_slope: PackedFloat32Array = PackedFloat32Array()
var _falls: PackedFloat32Array = PackedFloat32Array()


# =============================================================================
# LIFECYCLE
# =============================================================================

func _init() -> void:
	name = "HorizonRange"
	_land_material = ShaderMaterial.new()
	_land_material.shader = LAND_SHADER
	if EnvironmentVisuals.detect_rendering_method() != "gl_compatibility":
		# The mountain throws its shadow several hundred metres there: under a low
		# sun the first slopes beyond the rim would be lit, and the rim a hard edge
		_land_material.shader = Shader.new()
		_land_material.shader.code = LAND_SHADER.code.replace(", shadows_disabled", "")
	# In fog the sky comes through the land, which makes it a transparent thing:
	# it goes before clouds, falling snow and the light over base camp
	_land_material.render_priority = -1


# =============================================================================
# PUBLIC API
# =============================================================================

## (Re)build everything round the terrain now loaded in the service
func build(terrain: TerrainService) -> void:
	start(terrain)
	step(TerrainDetail.NEVER)


## Begin to do so; step() goes on with it
func start(terrain: TerrainService) -> void:
	if terrain == null or terrain.generator == null or not terrain.is_loaded() or terrain.load_serial == _built_serial:
		return
	_built_serial = terrain.load_serial
	_build_usec = 0
	_part = 0
	_steps = [
		_whole(func() -> void:
			_clear()
			_read_mountain(terrain)
			_find_middle_line(terrain.grid)
			_read_rim(terrain)),
		_whole(func() -> void:
			_measure_levels(terrain.grid)
			_place_eyes()),
		_whole(_lay_out_rows),
		_whole(_raise_peaks),
		_shape_flanks,
		_shape_land,
		_whole(func() -> void: _find_normals(_row_start.size())),
		_whole(_paint_flanks),
		_whole(_paint_land),
		_build_flanks.bind(terrain),
		_whole(_build_land),
		_whole(_plant_trees),
		_whole(func() -> void:
			_dress_land(terrain)
			print("[HorizonRange] %s: %d massifs, valley floor at %.0f m, %.1f k triangles and %d trees" % [
				terrain.current_mountain, _peaks.size(), _lowest - VALLEY_DEPTH, triangle_count / 1000.0, tree_places.size()])),
	]


## Go on building until this time (Time.get_ticks_usec). True when all is there
func step(until_usec: int) -> bool:
	var started := Time.get_ticks_usec()
	var was_building := is_building()
	while is_building():
		if _steps[0].call(_part):
			_steps.pop_front()
			_part = 0
		else:
			_part += 1
		if Time.get_ticks_usec() >= until_usec:
			break
	_build_usec += Time.get_ticks_usec() - started
	if was_building and not is_building():
		build_ms = roundi(_build_usec / 1000.0)
		print("[HorizonRange] Built in %d ms" % build_ms)
	return not is_building()


func is_building() -> bool:
	return not _steps.is_empty()


## A step that does its work in one go
static func _whole(work: Callable) -> Callable:
	return func(_which: int) -> bool:
		work.call()
		return true


## The ground at the rim may have changed (an avalanche, a fallen bridge): let
## the flanks begin at its new heights again. Only what lies outside the change
## is worked out anew
func follow_rim(terrain: TerrainService) -> void:
	if terrain == null or terrain.load_serial != _built_serial:
		return
	# (What has not been begun yet will read the rim as it is by then)
	if is_building() and _build_usec == 0:
		return
	step(TerrainDetail.NEVER)
	# (A vertex leans with its neighbours)
	var read := _rim_in(terrain.changed_area.grow(1.5 * terrain.grid.cell_size))
	if read.is_empty():
		return
	# (Copies: a packed array is handed on by reference)
	var old := _rim.duplicate()
	var old_shares := _rim_shares.duplicate()
	var old_traits := _rim_traits.duplicate()
	var old_normals := _rim_normals.duplicate()
	_read_rim(terrain, read)
	# What is to be done again: the changed parts of the rim and a little more to
	# either side, since the slopes outside lean with their neighbours
	var count := _rim.size() - 1
	var again := PackedByteArray()
	again.resize(count + 1)
	for i in read:
		# (Beside an edit a vertex may stay where it is and still lean another
		# way, and fresh debris on snow is snow of another kind)
		if _rim[i].y == old[i].y and _rim_normals[i] == old_normals[i] and _rim_shares[i] == old_shares[i] and _rim_traits[i] == old_traits[i]:
			continue
		for beside in range(i - _land_stride, i + _land_stride + 1):
			again[posmod(beside, count)] = 1
	again[count] = again[0]
	if not again.has(1):
		return
	# The change dies away over the first few rows
	for row in range(FLANK_ROWS.size()):
		var part := 1.0 - smoothstep(0.0, 30.0, FLANK_ROWS[row])
		if part <= 0.0:
			break
		var slots := _row_slots[row]
		for k in _marked(slots, again):
			if row == 0:
				_points[k] = _rim[slots[k]]
			else:
				_points[_row_start[row] + k].y += (_rim[slots[k]].y - old[slots[k]].y) * part
	_find_normals(FLANK_ROWS.size(), again)
	_paint_flanks(again)
	for piece in range(_flanks.size()):
		if again.slice(_cuts[piece], _cuts[piece + 1] + 1).has(1):
			_dress_flank(piece)


## Which of the points of a row belong to rim vertices that are marked with a 1 (all
## of them where nothing is marked at all)
static func _marked(slots: PackedInt32Array, marks: PackedByteArray) -> PackedInt32Array:
	if marks.is_empty():
		return PackedInt32Array(range(slots.size()))
	var found := PackedInt32Array()
	var from := marks.find(1)
	while from >= 0:
		var to := marks.find(0, from)
		if to < 0:
			to = marks.size()
		for k in range(slots.bsearch(from), slots.bsearch(to)):
			found.append(k)
		from = marks.find(1, to) if to < marks.size() else -1
	return found


## The haze the far edge melts into takes the colour of the sky behind it
func set_haze_color(color: Color) -> void:
	_land_material.set_shader_parameter("haze_color", color)


## How much of the land is still to be made out (1 = clear day, 0 = swallowed by
## the murk). The sky comes through the ridges on the way: covered in fog they
## never have quite its colour, and the ghost of a ridge in a whiteout would give
## the horizon away. The rest stays as a floor of haze, or the darker half of the
## sky would show below the horizon
func set_fade(alpha: float) -> void:
	_land_material.set_shader_parameter("fade", clampf(alpha, 0.0, 1.0))


## The trees on the flanks sway with those of the mountain
func set_wind(strength: float, direction: Vector2) -> void:
	if _tree_material != null:
		_tree_material.set_shader_parameter("wind_strength", strength)
		_tree_material.set_shader_parameter("wind_direction", direction)


func _clear() -> void:
	for node in get_children():
		remove_child(node)
		node.queue_free()
	_flanks.clear()
	_far_flanks.clear()
	_flank_indices.clear()
	_land = null
	_trees.clear()
	triangle_count = 0
	tree_places.clear()


# =============================================================================
# THE MOUNTAIN IT GOES ROUND
# =============================================================================

## Heights, climate and the way down the mountain
func _read_mountain(terrain: TerrainService) -> void:
	_lowest = terrain.terrain_bounds_min.y
	_highest = maxf(terrain.terrain_bounds_max.y, _lowest + 50.0)
	_seed = hash(terrain.current_mountain + "/surroundings")
	_snow_line = terrain.surface_classifier.snow_line
	var temperature := -12.0
	var db := ServiceLocator.get_service("MountainDatabase") as MountainDatabase
	if db != null and db.get_mountain(terrain.current_mountain) != null:
		temperature = db.get_mountain(terrain.current_mountain).typical_temperature
	_warmth = clampf((temperature + 25.0) / 20.0, 0.0, 1.0)
	# The forest ends as high as the mountain's own
	var treeline := lerpf(0.35, 0.68, _warmth)
	if terrain.scatter != null and terrain.scatter.built_serial == terrain.load_serial:
		treeline = terrain.scatter.treeline_fraction
	_treeline = lerpf(_lowest, _highest, treeline)


## The line that everything out here goes round: along the longer side, and as far
## from either end as from the sides
func _find_middle_line(grid: TerrainGrid) -> void:
	var size := grid.extent()
	_middle = Vector3(grid.origin.x + size.x * 0.5, 0.0, grid.origin.y + size.y * 0.5)
	_half_line = absf(size.y - size.x) * 0.5
	_axis = Vector2(0.0, 1.0) if size.y >= size.x else Vector2(1.0, 0.0)
	_first_side = PI * (0.75 if size.y >= size.x else 0.25)


## The rim vertices in an area, seen from above
func _rim_in(area: Rect2) -> PackedInt32Array:
	var found := PackedInt32Array()
	for side in range(4):
		var start := Vector2(_rim[_corners[side]].x, _rim[_corners[side]].z)
		var end := Vector2(_rim[_corners[side + 1]].x, _rim[_corners[side + 1]].z)
		var steps := _corners[side + 1] - _corners[side]
		var way := (end - start) / steps
		# The area as one sees it from the corner, looking along this side
		var a := area.position - start
		var b := area.end - start
		if a.cross(way) * b.cross(way) > 0.0:
			continue
		var near := minf(a.dot(way), b.dot(way)) / way.length_squared()
		var far := maxf(a.dot(way), b.dot(way)) / way.length_squared()
		for k in range(maxi(ceili(near), 0), mini(floori(far), steps - 1) + 1):
			found.append(_corners[side] + k)
	return found


## The edge of the terrain, vertex by vertex, exactly as TerrainGenerator draws it.
## only: these vertices, in order (without any: all of them)
func _read_rim(terrain: TerrainService, only: PackedInt32Array = PackedInt32Array()) -> void:
	var grid := terrain.grid
	var cell := grid.cell_size
	var res := grid.chunk_resolution
	var width := grid.width
	var depth := grid.depth
	_corners = PackedInt32Array([0, width, width + depth, 2 * width + depth, 2 * (width + depth)])
	var count := _corners[4]
	_rim.resize(count + 1)
	_rim_shares.resize(count + 1)
	_rim_traits.resize(count + 1)
	_rim_normals.resize(count + 1)
	_rim_slope.resize(count + 1)
	var heights := grid.heights
	# Once round, clockwise seen from above, from the corner of least x and z
	var starts: Array[Vector2i] = [Vector2i(0, 0), Vector2i(width, 0), Vector2i(width, depth), Vector2i(0, depth)]
	var ways: Array[Vector2i] = [Vector2i(1, 0), Vector2i(0, 1), Vector2i(-1, 0), Vector2i(0, -1)]
	var into: Array[Vector2i] = [Vector2i(0, 1), Vector2i(-1, 0), Vector2i(0, -1), Vector2i(1, 0)]
	var side := 0
	for i in (PackedInt32Array(range(count)) if only.is_empty() else only):
		while i >= _corners[side + 1]:
			side += 1
		var place := starts[side] + ways[side] * (i - _corners[side])
		var x := place.x
		var z := place.y
		# Where a chunk is missing the rim goes on level
		var height := _rim[i - 1].y if i > 0 else 0.0
		var square := Vector2i(mini(x / res, grid.squares.x - 1), mini(z / res, grid.squares.y - 1))
		if grid.has_square(square):
			var vertex := _vertex(grid, square, x, z)
			height = heights[vertex]
			_rim_normals[i] = Vector3(
				heights[_vertex(grid, square, x - 1, z)] - heights[_vertex(grid, square, x + 1, z)],
				2.0 * cell,
				heights[_vertex(grid, square, x, z - 1)] - heights[_vertex(grid, square, x, z + 1)]
			).normalized()
			var inside := into[side] * 8
			_rim_slope[i] = clampf((height - heights[_vertex(grid, square, x + inside.x, z + inside.y)]) / (8.0 * cell), -1.0, 0.7)
			# (As it will be drawn when the climber comes there, whether or not
			# that chunk has been analysed yet)
			var type := terrain.surface_classifier.surface_at(vertex)
			_rim_shares[i] = terrain.generator.shares_of(type)
			_rim_traits[i] = terrain.generator.traits_of(type, height < _snow_line)
		else:
			_rim_normals[i] = Vector3.UP
			_rim_slope[i] = 0.0
			_rim_shares[i] = Color(1.0, 0.0, 0.0, 0.0)
			_rim_traits[i] = Vector2.ZERO
		_rim[i] = Vector3(grid.origin.x + x * cell, height, grid.origin.y + z * cell)
	_rim[count] = _rim[0]
	_rim_shares[count] = _rim_shares[0]
	_rim_traits[count] = _rim_traits[0]
	_rim_normals[count] = _rim_normals[0]
	_rim_slope[count] = _rim_slope[0]


## A vertex of the grid for a point on the rim of a square or beside it: the last
## one there is where the mountain ends
static func _vertex(grid: TerrainGrid, square: Vector2i, x: int, z: int) -> int:
	x = clampi(x, 0, grid.width - 1)
	z = clampi(z, 0, grid.depth - 1)
	var res := grid.chunk_resolution
	if not grid.has_square(Vector2i(x / res, z / res)):
		x = clampi(x, square.x * res, (square.x + 1) * res - 1)
		z = clampi(z, square.y * res, (square.y + 1) * res - 1)
	return z * grid.width + x


## The mean over reach values to either side, along a closed line whose last
## value is its first again; twice, so that it is smooth
func _smoothed(values: PackedFloat32Array, reach: int) -> PackedFloat32Array:
	var count := values.size() - 1
	var smooth := values.duplicate()
	for pass_number in range(2):
		var from := smooth.duplicate()
		var sum := 0.0
		for k in range(-reach, reach + 1):
			sum += from[posmod(k, count)]
		for i in range(count):
			smooth[i] = sum / (2 * reach + 1)
			sum += from[(i + reach + 1) % count] - from[posmod(i - reach, count)]
		smooth[count] = smooth[0]
	return smooth


# =============================================================================
# ROUND THE MIDDLE LINE
# =============================================================================
#
# A lap round the mountain, at any distance from its middle line, is two half
# circles with a straight side between them, begun at the north-western corner and
# run clockwise as seen from above. How far round a place lies is written as a
# Vector2: x is how far one has turned to get there (radians, 0 to TAU), y how
# much of the straight sides one has come along (metres, 0 to four times
# _half_line). It is the same however far out one walks. On a square mountain
# there is no straight part, and x is all there is to it.

## How far round a point lies, and in z its distance from the middle line
func _lap_of(point: Vector2) -> Vector3:
	var from := point - Vector2(_middle.x, _middle.z)
	var along := clampf(from.dot(_axis), -_half_line, _half_line)
	var out := from - _axis * along
	var turn := fposmod(out.angle() - LAP_START + 0.0001, TAU) - 0.0001
	var straight := 0.0
	if absf(turn - _first_side) < 0.0001:
		straight = along + _half_line
	elif absf(turn - _first_side - PI) < 0.0001:
		straight = 3.0 * _half_line - along
	elif turn > _first_side:
		straight = (2.0 if turn < _first_side + PI else 4.0) * _half_line
	return Vector3(turn, straight, out.length())


## The point so far round, at a distance from the middle line
func _place_at(lap: Vector2, away: float) -> Vector2:
	return Vector2(_middle.x, _middle.z) + _axis * _along_line(lap) + Vector2.from_angle(LAP_START + lap.x) * away


## Which point of the middle line is the nearest (metres from the middle, along
## _axis)
func _along_line(lap: Vector2) -> float:
	return lap.y - _half_line if lap.y <= 2.0 * _half_line else 3.0 * _half_line - lap.y


## Metres walked on a lap at this distance to get so far round, and all round
static func _way_to(lap: Vector2, away: float) -> float:
	return lap.x * away + lap.y


func _way_round(away: float) -> float:
	return TAU * away + 4.0 * _half_line


## How far round one is after so many metres
func _lap_after(way: float, away: float) -> Vector2:
	var side := 2.0 * _half_line
	var first := _first_side * away
	if way <= first:
		return Vector2(way / away, 0.0)
	if way <= first + side:
		return Vector2(_first_side, way - first)
	var second := first + side + PI * away
	if way <= second:
		return Vector2((way - side) / away, side)
	if way <= second + side:
		return Vector2(_first_side + PI, side + way - second)
	return Vector2((way - 2.0 * side) / away, 2.0 * side)


## How far two places lie apart as seen from the mountain: in radians on a square
## one, and as much for the same way along a straight side
func _apart(a: Vector2, b: Vector2) -> float:
	var way := absf(_way_to(a, NEAR_LAP) - _way_to(b, NEAR_LAP))
	return minf(way, _way_round(NEAR_LAP) - way) / NEAR_LAP


## The place so much further round (radians, as in _apart)
func _further(lap: Vector2, by: float) -> Vector2:
	return _lap_after(fposmod(_way_to(lap, NEAR_LAP) + by * NEAR_LAP, _way_round(NEAR_LAP)), NEAR_LAP)


## The height of the rim along the middle line, smoothed, and the highest ground
func _measure_levels(grid: TerrainGrid) -> void:
	var count := int(2.0 * _half_line / LEVEL_STEP) + 1
	_tops.resize(count)
	_tops.fill(-INF)
	var corner := (grid.origin - Vector2(_middle.x, _middle.z)).dot(_axis) + _half_line
	for z in range(0, grid.depth, 8):
		for x in range(0, grid.width, 8):
			var k := clampi(roundi((corner + (x * _axis.x + z * _axis.y) * grid.cell_size) / LEVEL_STEP), 0, count - 1)
			_tops[k] = maxf(_tops[k], grid.heights[z * grid.width + x])
	var sums := PackedFloat32Array()
	var found := PackedInt32Array()
	sums.resize(count)
	found.resize(count)
	for point in _rim:
		var along := (Vector2(point.x - _middle.x, point.z - _middle.z)).dot(_axis)
		var k := clampi(roundi((along + _half_line) / LEVEL_STEP), 0, count - 1)
		sums[k] += point.y
		found[k] += 1
	for k in range(count):
		sums[k] /= maxi(found[k], 1)
	for pass_number in range(2):
		var from := sums.duplicate()
		for k in range(count):
			var sum := 0.0
			for beside in range(k - 3, k + 4):
				sum += from[clampi(beside, 0, count - 1)]
			sums[k] = sum / 7.0
	_levels = sums


## How high the mountain is at this place of its middle line
func _level_at(along: float) -> float:
	var at := clampf((along + _half_line) / LEVEL_STEP, 0.0, float(_levels.size() - 1))
	var k := int(at)
	return lerpf(_levels[k], _levels[mini(k + 1, _levels.size() - 1)], at - float(k))


## Height of the valley floor beside this place of the middle line
func _floor_at(along: float) -> float:
	return _lowest - VALLEY_DEPTH + VALLEY_RISE * (_level_at(along) - minf(_levels[0], _levels[-1]))


## The same for a point anywhere
func _floor_under(x: float, z: float) -> float:
	return _floor_at(clampf(Vector2(x - _middle.x, z - _middle.z).dot(_axis), -_half_line, _half_line))


# =============================================================================
# THE SHAPE OF THE LAND
# =============================================================================

## Where the points of each row lie, seen from above
func _lay_out_rows() -> void:
	var count := _corners[4]
	_land_stride = maxi(roundi(float(count) / LAND_POINTS), 1)
	_cuts = PackedInt32Array()
	for side in range(4):
		var length := _corners[side + 1] - _corners[side]
		var pieces := ceili(float(length) / PIECE)
		for k in range(pieces):
			_cuts.append(_corners[side] + length * k / pieces)
	_cuts.append(count)

	# How far round each rim vertex lies, and how far from the middle line
	var laps := PackedVector2Array()
	var radii := PackedFloat32Array()
	laps.resize(count + 1)
	radii.resize(count + 1)
	_mean_radius = 0.0
	for i in range(count):
		var lap := _lap_of(Vector2(_rim[i].x, _rim[i].z))
		laps[i] = Vector2(lap.x, lap.y)
		radii[i] = lap.z
		_mean_radius += radii[i]
	_mean_radius /= count
	laps[count] = Vector2(TAU, 4.0 * _half_line)
	radii[count] = radii[0]

	_row_away = PackedFloat32Array(FLANK_ROWS)
	var away := FLANK_ROWS[FLANK_ROWS.size() - 1]
	while _mean_radius + away < OUTER_RADIUS:
		away += maxf(25.0, (_mean_radius + away) * 0.036)
		_row_away.append(minf(away, OUTER_RADIUS - _mean_radius))

	_row_slots.clear()
	_row_start.clear()
	var slots_by_stride := {}
	var total := 0
	for row in range(_row_away.size()):
		var stride: int = FLANK_STRIDES[row] if row < FLANK_STRIDES.size() else _land_stride
		if not slots_by_stride.has(stride):
			var slots := PackedInt32Array()
			for piece in range(_cuts.size() - 1):
				for i in range(_cuts[piece], _cuts[piece + 1], stride):
					slots.append(i)
			slots.append(count)
			slots_by_stride[stride] = slots
		_row_slots.append(slots_by_stride[stride])
		_row_start.append(total)
		total += _row_slots[row].size()

	# Close to the mountain a point lies straight out from its rim vertex, further
	# off they are spread evenly
	_points.resize(total)
	_rays.resize(total)
	for row in range(_row_away.size()):
		var slots := _row_slots[row]
		var at := _row_start[row]
		away = _row_away[row]
		var round_part := smoothstep(ROUND_FROM, ROUND_AT, away)
		for k in range(slots.size()):
			var i := slots[k]
			var radius := lerpf(radii[i], _mean_radius, round_part) + away
			var all_round := _way_round(radius)
			var way := lerpf(_way_to(laps[i], radius), all_round * k / (slots.size() - 1), round_part)
			var lap := _lap_after(way, radius)
			var place := _place_at(lap, radius)
			_points[at + k] = Vector3(place.x, _lowest, place.y)
			_rays[at + k] = Vector2.from_angle(LAP_START + lap.x) + _axis * (_along_line(lap) / NEAR_LAP)
	for i in range(count + 1):
		_points[i] = _rim[i]


## The massifs, each with its own shape. Where the mountain's highest edge is a
## ridge runs on to the highest of them; where it is lowest the valley is open
func _raise_peaks() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = _seed
	_peaks.clear()

	var heights := PackedFloat32Array()
	for point in _rim:
		heights.append(point.y)
	heights = _smoothed(heights, maxi(heights.size() / 16, 1))
	var top_at := 0
	var low_at := 0
	for i in range(heights.size()):
		if heights[i] > heights[top_at]:
			top_at = i
		if heights[i] < heights[low_at]:
			low_at = i
	var top_lap := _lap_of(Vector2(_rim[top_at].x, _rim[top_at].z))
	var low_lap := _lap_of(Vector2(_rim[low_at].x, _rim[low_at].z))
	var up := Vector2(top_lap.x, top_lap.y)
	_down = Vector2(low_lap.x, low_lap.y)
	# A second, lower ridge on the side where there is more room for it
	var round_near := _way_round(NEAR_LAP)
	var side := -1.0 if fposmod(_way_to(_down, NEAR_LAP) - _way_to(up, NEAR_LAP), round_near) > round_near * 0.5 else 1.0
	_ridges = [up, _further(up, -side * rng.randf_range(1.5, 1.9))]
	_ridge_marks = PackedFloat32Array([1.0, rng.randf_range(0.55, 0.8)])
	_lake = _place_at(_further(_down, rng.randf_range(-0.25, 0.25)), LAKE_AWAY)

	# The neighbours at the end of the two ridges
	_add_peak(rng, up, rng.randf_range(1330.0, 1450.0), rng.randf_range(110.0, 170.0), 1.0)
	_add_peak(rng, _ridges[1], rng.randf_range(1400.0, 1550.0), rng.randf_range(-40.0, 40.0), 1.0)
	# Low ones close by, middling ones behind them, high ones on the skyline.
	# (Metres from the middle line, how many round a square mountain, how often one
	# is left out, how high they are over the summit, and how little they come down
	# with the mountain)
	for ring: Array in [
		[1640.0, 7, 0.3, -130.0, 10.0, 0.25],
		[2150.0, 10, 0.2, -80.0, 220.0, 0.35],
		[2900.0, 15, 0.13, 80.0, 470.0, 0.5],
	]:
		var phase := rng.randf()
		var all_round := _way_round(ring[0])
		var count := roundi(ring[1] * all_round / (TAU * ring[0]))
		for k in range(count):
			var lap := _lap_after(fposmod(phase + (k + rng.randf_range(-0.3, 0.3)) / count, 1.0) * all_round, ring[0])
			var away: float = ring[0] * rng.randf_range(0.93, 1.07)
			var top := rng.randf_range(ring[3], ring[4])
			if rng.randf() < ring[2]:
				continue
			# The valley stays open below base camp, as far as one sees, and nothing
			# stands in front of the two neighbours
			var room := 0.24 * (1.0 - smoothstep(1500.0, 3000.0, away)) + 0.38
			if _apart(lap, _down) < room * 1.3:
				continue
			if away < 2000.0 and (_apart(lap, up) < 0.6 or _apart(lap, _ridges[1]) < 0.45):
				continue
			_add_peak(rng, lap, away, top, ring[5])


## A massif so far round the mountain, away metres from its middle line. over: how
## high it is over the summit; beside the lower parts of a long mountain it stays
## as far below that as they are, but for the part kept.
func _add_peak(rng: RandomNumberGenerator, lap: Vector2, away: float, over: float, kept: float) -> void:
	var peak := Peak.new()
	peak.lap = lap
	peak.away = away
	var place := _place_at(lap, away)
	peak.x = place.x
	peak.z = place.y
	var along := _along_line(lap)
	peak.top = _highest + over - (1.0 - kept) * (maxf(_levels[0], _levels[-1]) - _level_at(along))
	peak.ground = _floor_at(along)
	peak.ridges = 3 if rng.randf() < 0.65 else 4
	peak.turn = rng.randf() * TAU
	peak.bend = rng.randf_range(-0.7, 0.7)
	# The colder the range, the steeper
	peak.face_fall = rng.randf_range(1.0, 1.3) + 0.12 * (1.0 - _warmth)
	peak.ridge_fall = rng.randf_range(0.5, 0.75)
	peak.reach = (peak.top - peak.ground) / (peak.face_fall * (1.0 - PEAK_HOLLOW))
	# One face in two holds a glacier, on a cold range nearly every one
	if rng.randf() < 0.95 - 0.5 * _warmth:
		# It flows down between two ridges, on the side that is seen
		var toward := LAP_START + lap.x + PI + rng.randf_range(-0.6, 0.6)
		var part := TAU / peak.ridges
		peak.glacier = peak.turn + part * (roundf((toward - peak.turn) / part - 0.5) + 0.5)
	_peaks.append(peak)


## The flanks: they leave the rim as steeply as the ground does there, turn over
## into faces and ridges, and break up into ribs and gullies further down. A row at
## a time, after what they begin with
func _shape_flanks(part: int) -> bool:
	if part == 0:
		_measure_falls()
	else:
		_shape_flank_row(part)
	return part + 1 >= _row_away.size() or _row_away[part + 1] > FLANK_REACH


func _measure_falls() -> void:
	var count := _corners[4]
	var raw := PackedFloat32Array()
	raw.resize(count + 1)
	for i in range(count + 1):
		raw[i] = _rim[i].y
	_near_rim = _smoothed(raw, 5)
	_broad_rim = _smoothed(raw, 32)
	_broad_slope = _smoothed(_rim_slope, 10)
	var ribs := _rib_noise()
	_falls.resize(count + 1)
	for i in range(count + 1):
		var place := _lap_of(Vector2(_rim[i].x, _rim[i].z))
		var lap := Vector2(place.x, place.y)
		var ridge := 0.0
		for k in range(_ridges.size()):
			ridge = maxf(ridge, _ridge_marks[k] * exp(-_apart(lap, _ridges[k]) / 0.24))
		# Towards the valley the ground goes on more gently
		var gentle := 1.0 - smoothstep(0.35, 1.1, _apart(lap, _down))
		var ray := _rays[i] * 1.3
		var face := FACE_FALL * (1.0 + 0.22 * ribs.get_noise_2d(ray.x + 9.0, ray.y)) * (1.0 - 0.32 * gentle)
		_falls[i] = lerpf(face, RIDGE_FALL, ridge)


func _rib_noise() -> FastNoiseLite:
	var ribs := FastNoiseLite.new()
	ribs.seed = _seed
	ribs.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	ribs.frequency = 1.0
	ribs.fractal_type = FastNoiseLite.FRACTAL_RIDGED
	ribs.fractal_octaves = 3
	return ribs


func _shape_flank_row(row: int) -> void:
	var ribs := _rib_noise()
	var bumps := FastNoiseLite.new()
	bumps.seed = _seed + 1
	bumps.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	bumps.frequency = 1.0 / 26.0
	bumps.fractal_octaves = 2
	var away := _row_away[row]
	var slots := _row_slots[row]
	var at := _row_start[row]
	var to_near := smoothstep(0.0, 14.0, away)
	var to_broad := smoothstep(10.0, 95.0, away)
	var carried := 24.0 * (1.0 - exp(-away / 24.0))
	var fallen := away - 42.0 * (1.0 - exp(-away / 42.0))
	var rib_height := 24.0 * smoothstep(5.0, 110.0, away) + 34.0 * smoothstep(90.0, 380.0, away)
	var bump_height := 1.3 * smoothstep(0.0, 10.0, away) + 4.0 * smoothstep(10.0, 80.0, away)
	var down := away / 330.0
	# (In the end it goes under the ground out there)
	var sunk := 400.0 * smoothstep(0.7 * FLANK_REACH, FLANK_REACH, away)
	for k in range(slots.size() - 1):
		var i := slots[k]
		var point := _points[at + k]
		var height := lerpf(lerpf(_rim[i].y, _near_rim[i], to_near), _broad_rim[i], to_broad)
		height += _broad_slope[i] * carried - _falls[i] * fallen - sunk
		# Ribs run down the fall line: the noise is drawn out that way
		var ray := _rays[at + k] * 5.2
		height += rib_height * (ribs.get_noise_3d(ray.x, down, ray.y) - 0.25)
		height += bump_height * bumps.get_noise_2dv(Vector2(point.x, point.z))
		point.y = height
		_points[at + k] = point
	_points[at + slots.size() - 1] = _points[at]


## The valley, the massifs and the lake, joined to the foot of the flanks. A row at
## a time, from the last one of the flanks on
func _shape_land(part: int) -> bool:
	var first_row := FLANK_ROWS.size() - 1
	if part == 0:
		_land_shares.resize(_points.size() - _row_start[first_row])
		_land_shares.fill(Color(0.0, 0.0, 0.0, 0.0))
	_shape_land_row(first_row + part)
	if first_row + part + 1 < _row_away.size():
		return false
	_point_the_summits()
	return true


func _shape_land_row(row: int) -> void:
	var away := _row_away[row]
	if away < 200.0:
		return
	var rough := FastNoiseLite.new()
	rough.seed = _seed + 2
	rough.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	rough.frequency = 1.0 / 520.0
	rough.fractal_type = FastNoiseLite.FRACTAL_RIDGED
	rough.fractal_octaves = 4
	rough.fractal_gain = 0.52
	var rolling := FastNoiseLite.new()
	rolling.seed = _seed + 3
	rolling.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	rolling.frequency = 1.0 / 640.0
	rolling.fractal_octaves = 2

	var first_row := FLANK_ROWS.size() - 1
	var lake_along := Vector2.from_angle(LAP_START + _down.x + PI * 0.5)
	var lake_level := _floor_under(_lake.x, _lake.y) - 8.0
	var at := _row_start[row]
	var count := _row_slots[row].size() - 1
	var radius := _mean_radius + away
	var land := PackedFloat32Array()
	var bend := PackedFloat32Array()
	var ice := PackedFloat32Array()
	land.resize(count)
	bend.resize(count)
	ice.resize(count)
	land.fill(-INF)
	# (The middle of the valley, and side valleys that rise away from it)
	var rise := maxf(radius - 1300.0, 0.0) * 0.045
	# (From one end of a long mountain the last massifs at the other end are seen
	# from the side: they come down to the ground before it ends)
	var left_standing := 1.0 - smoothstep(PEAKS_END, OUTER_RADIUS - 40.0, radius)
	for k in range(count):
		var point := _points[at + k]
		bend[k] = rolling.get_noise_2d(point.x, point.z)

	# The massifs, each only over the part of the row that it reaches
	if away >= ROUND_AT:
		for peak in _peaks:
			if absf(radius - peak.away) >= peak.reach:
				continue
			var half_ridges := 0.5 * peak.ridges
			# One that would stand out over the edge of the land falls steeply
			# behind its summit: seen from the side it still comes to a point
			var behind := 0.0
			if peak.away + peak.reach > OUTER_RADIUS:
				behind = maxf(radius - peak.away, 0.0) * 0.8
			# From the point nearest to it on to either side, for as long as it
			# reaches
			var nearest := _slot_at(peak.lap, radius, count)
			var found := PackedInt32Array()
			for way: int in [1, -1]:
				for step in range(0 if way > 0 else 1, count / 2):
					var k := posmod(nearest + way * step, count)
					if Vector2(_points[at + k].x - peak.x, _points[at + k].z - peak.z).length() >= peak.reach:
						break
					found.append(k)
			for k in found:
				var point := _points[at + k]
				var dx := point.x - peak.x
				var dz := point.z - peak.z
				var distance := sqrt(dx * dx + dz * dz)
				var part := distance / peak.reach
				var around := atan2(dz, dx)
				var turned := around - peak.turn + peak.bend * part + 0.5 * bend[k]
				# 0 on a ridge, 1 in the middle of a face
				var face := absf(sin(half_ridges * turned))
				face = maxf(face * (2.0 - face), part * part)
				var fall := lerpf(peak.ridge_fall, peak.face_fall, face)
				var height := peak.top - distance * fall * (1.0 - PEAK_HOLLOW * part) - behind
				if height > land[k]:
					land[k] = height
					ice[k] = 0.0
					if peak.glacier > -10.0:
						var beside := absf(wrapf(around - peak.glacier + peak.bend * part + 0.5 * bend[k], -PI, PI)) * half_ridges
						ice[k] = (1.0 - smoothstep(0.35, 0.75, beside)) * smoothstep(0.12, 0.25, part) * (1.0 - smoothstep(0.5, 0.62, part))

	for k in range(count):
		var point := _points[at + k]
		var ridge := rough.get_noise_2d(point.x, point.z)
		var bottom := _floor_under(point.x, point.z)
		var ground := bottom + 26.0 * bend[k] + rise * (1.0 + bend[k])
		var height := land[k]
		var above := clampf((height - bottom) / 380.0, 0.0, 1.0)
		# Spurs and gullies, more of them the higher the ground; ice fills them
		height += above * (1.0 - 0.8 * ice[k]) * 120.0 * (ridge - 0.35)
		if left_standing < 1.0 and height > ground:
			height = lerpf(ground, height, left_standing)
		height = _join(height, ground, 45.0)
		if away < FLANK_REACH:
			# (Close to the rim only the flank counts)
			var held := height - 500.0 * (1.0 - smoothstep(200.0, 420.0, away))
			height = _join(point.y, held, 60.0)
		# The lake lies level
		var to_lake := Vector2(point.x - _lake.x, point.z - _lake.y)
		var beside_lake := Vector2(to_lake.dot(lake_along) / LAKE_LENGTH, to_lake.cross(lake_along) / LAKE_WIDTH).length()
		height = lerpf(lake_level, height, smoothstep(1.05, 1.7, beside_lake))
		point.y = height
		_points[at + k] = point
		_land_shares[at + k - _row_start[first_row]] = Color(0.0, ice[k] * above, 0.0, clampf(ridge * 0.5 + 0.5, 0.0, 1.0))
	_points[at + count] = _points[at]
	_land_shares[at + count - _row_start[first_row]] = _land_shares[at - _row_start[first_row]]


## The point of a row that lies nearest to a place, by how far round it is
func _slot_at(lap: Vector2, radius: float, count: int) -> int:
	return posmod(roundi(_way_to(lap, radius) / _way_round(radius) * count), count)


## The rows pass a summit by on either side, which would leave it with a flat
## top: the nearest point of the nearest row moves onto it
func _point_the_summits() -> void:
	for peak in _peaks:
		var row := 0
		var gap := INF
		for candidate in range(FLANK_ROWS.size(), _row_start.size() - 1):
			var from_row := absf(_mean_radius + _row_away[candidate] - peak.away)
			if from_row < gap:
				gap = from_row
				row = candidate
		var count := _row_slots[row].size() - 1
		var k := _slot_at(peak.lap, _mean_radius + _row_away[row], count)
		var at := _row_start[row]
		var top := _points[at + k].y
		for beside: float in [_points[at + posmod(k - 1, count)].y, _points[at + k + 1].y, _points[_row_start[row - 1] + k].y, _points[_row_start[row + 1] + k].y]:
			top = maxf(top, beside)
		if top > peak.top + 60.0:
			continue  # It lies in the flank of a higher one
		_points[at + k] = Vector3(peak.x, maxf(top + 8.0, minf(peak.top, top + 35.0)), peak.z)
		if k == 0:
			_points[at + count] = _points[at]


## The higher of two grounds, rounded off where they meet
static func _join(a: float, b: float, width: float) -> float:
	var near := maxf(width - absf(a - b), 0.0) / width
	return maxf(a, b) + near * near * width * 0.25


## The normals of the first rows, from the points round each point. only: 1 for
## each rim vertex whose points are to be done, the others stay as they are
func _find_normals(rows: int, only: PackedByteArray = PackedByteArray()) -> void:
	_normals.resize(_points.size())
	for i in range(_rim_normals.size()):
		_normals[i] = _rim_normals[i]
	for row in range(1, rows):
		var at := _row_start[row]
		var size := _row_slots[row].size()
		# The rows inside and outside, or this one where they have other points
		var inside := _row_start[row - 1] if _row_slots[row - 1].size() == size else at
		var outside := at
		if row + 1 < _row_start.size() and _row_slots[row + 1].size() == size:
			outside = _row_start[row + 1]
		if inside == outside:
			outside = at
		for k in _marked(_row_slots[row], only):
			if k == size - 1:
				continue
			var out := _points[outside + k] - _points[inside + k]
			var along := _points[at + k + 1] - _points[at + (k - 1 if k > 0 else size - 2)]
			_normals[at + k] = along.cross(out).normalized()
		_normals[at + size - 1] = _normals[at]


# =============================================================================
# WHAT IT IS MADE OF
# =============================================================================

## The flanks, in the shares and traits of the terrain's own material: like the
## ground at the rim at first, rock where it is steep and where the wind has
## blown it clear, snow elsewhere
func _paint_flanks(only: PackedByteArray = PackedByteArray()) -> void:
	var rows := FLANK_ROWS.size()
	var count := _row_start[rows - 1] + _row_slots[rows - 1].size()
	_flank_shares.resize(count)
	_flank_traits.resize(count)
	var patches := FastNoiseLite.new()
	patches.seed = _seed + 4
	patches.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	patches.frequency = 1.0 / 34.0
	patches.fractal_octaves = 3
	for row in range(rows):
		var at := _row_start[row]
		var slots := _row_slots[row]
		var away := _row_away[row]
		for k in _marked(slots, only):
			var i := slots[k]
			var index := at + k
			if row == 0:
				_flank_shares[index] = _rim_shares[i]
				_flank_traits[index] = _rim_traits[i]
				continue
			var point := _points[index]
			var patch := patches.get_noise_2d(point.x, point.z)
			var flat := maxf(_normals[index].y, 0.05)
			var steep := sqrt(1.0 - minf(flat * flat, 1.0)) / flat
			var rock := smoothstep(0.86, 1.02, steep + 0.55 * patch)
			var snow_free := 1.0 - smoothstep(-6.0, 6.0, point.y - _snow_line + 26.0 * patch)
			var scree := maxf(smoothstep(0.2, 0.34, patch), snow_free) * (1.0 - rock)
			var own := Color(rock, 0.0, scree, 0.0)
			# The ground at the rim goes on in tongues of different length
			var kept := 1.0 - smoothstep(2.0, 30.0, away + 26.0 * patch)
			_flank_shares[index] = own.lerp(_rim_shares[i], kept)
			_flank_traits[index] = Vector2(
				lerpf(0.5 * (1.0 - snow_free), _rim_traits[i].x, kept),
				lerpf(0.35, _rim_traits[i].y, kept)
			)


## The land beyond, for horizon_ground.gdshader: rock (red), glacier (green),
## forest (blue), and how far a place stands out as a rib (alpha)
func _paint_land() -> void:
	var stands := FastNoiseLite.new()
	stands.seed = _seed + 5
	stands.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	stands.frequency = 1.0 / 240.0
	stands.fractal_octaves = 3
	var from := _row_start[FLANK_ROWS.size() - 1]
	for index in range(from, _points.size()):
		var point := _points[index]
		var share := _land_shares[index - from]
		var flat := maxf(_normals[index].y, 0.05)
		var steep := sqrt(1.0 - minf(flat * flat, 1.0)) / flat
		share.r = smoothstep(0.7, 1.35, steep + 0.4 * (share.a - 0.6))
		if point.y < _treeline + 60.0:
			var stand := stands.get_noise_2d(point.x, point.z)
			var wood := 1.0 - smoothstep(-70.0, 20.0, point.y - _treeline + 60.0 * stand)
			# On the floor of the valley the meadows are open
			var meadow := 1.0 - smoothstep(20.0, 75.0, point.y - _floor_under(point.x, point.z))
			wood *= smoothstep(-0.35, -0.05, stand - 0.42 * meadow)
			share.b = wood * (1.0 - smoothstep(0.85, 1.15, steep))
		_land_shares[index - from] = share


## The colours of the mountain's rock, and what the shader has to know of places
func _dress_land(terrain: TerrainService) -> void:
	var palette := MountainPalette.for_mountain(terrain.current_mountain)
	var ground := terrain.generator.terrain_material as ShaderMaterial
	if ground != null:
		_land_material.set_shader_parameter("noise_map", ground.get_shader_parameter("noise_map"))
	_land_material.set_shader_parameter("rock_light", palette.rock_light)
	_land_material.set_shader_parameter("rock_dark", palette.rock_dark)
	_land_material.set_shader_parameter("bed_dip", palette.bed_dip)
	_land_material.set_shader_parameter("bed_height", palette.bed_height * 6.0)
	var half_way := (_level_at(-_half_line) + _level_at(_half_line)) * 0.5
	_land_material.set_shader_parameter("middle", Vector3(_middle.x, half_way, _middle.z))
	_land_material.set_shader_parameter("line_along", _axis)
	_land_material.set_shader_parameter("line_half", _half_line)
	_land_material.set_shader_parameter("line_rise", (_level_at(_half_line) - half_way) / maxf(_half_line, 1.0))
	_land_material.set_shader_parameter("melt_from", MELT_FROM)
	_land_material.set_shader_parameter("melt_at", OUTER_RADIUS - 60.0)
	_land_material.set_shader_parameter("snow_on_trees", lerpf(0.75, 0.35, _warmth))
	var along := Vector2.from_angle(LAP_START + _down.x + PI * 0.5)
	_land_material.set_shader_parameter("lake_middle", _lake)
	_land_material.set_shader_parameter("lake_along", along / LAKE_LENGTH)
	_land_material.set_shader_parameter("lake_across", Vector2(-along.y, along.x) / LAKE_WIDTH)


# =============================================================================
# MESHES
# =============================================================================

## The flanks, piece by piece
func _build_flanks(piece: int, terrain: TerrainService) -> bool:
	var flank := _new_instance("Flank%d" % piece)
	flank.material_override = terrain.generator.terrain_material
	flank.visibility_range_end = FAR_FROM
	_flanks.append(flank)
	var far := _new_instance("FarFlank%d" % piece)
	far.material_override = terrain.generator.terrain_material
	far.visibility_range_begin = FAR_FROM
	_far_flanks.append(far)
	_dress_flank(piece)
	triangle_count += flank.mesh.surface_get_array_index_len(0) / 3
	return piece + 2 >= _cuts.size()


func _build_land() -> void:
	_land = _new_instance("Land")
	_land.mesh = _land_mesh()
	_land.material_override = _land_material
	triangle_count += _land.mesh.surface_get_array_index_len(0) / 3


## Give a piece of the flanks its two meshes. (Which of them is drawn goes by the
## middle of its box, so they have to have the same)
func _dress_flank(piece: int) -> void:
	_flanks[piece].mesh = _flank_mesh(piece, false)
	_far_flanks[piece].mesh = _flank_mesh(piece, true)
	var box := _flanks[piece].mesh.get_aabb()
	_flanks[piece].custom_aabb = box
	_far_flanks[piece].custom_aabb = box


func _new_instance(label: String) -> MeshInstance3D:
	var instance := MeshInstance3D.new()
	instance.name = label
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(instance)
	return instance


## The part of the first rows that lies before one piece of the rim; seen from
## afar, only some of its points
func _flank_mesh(piece: int, from_afar: bool) -> ArrayMesh:
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var shares := PackedColorArray()
	var traits := PackedVector2Array()
	var indices := PackedInt32Array()
	# The apron under the rim comes first, looking inwards
	var row_slots: Array[PackedInt32Array] = []
	var row_first := PackedInt32Array()
	var rows: Array = FAR_ROWS if from_afar else range(FLANK_ROWS.size())
	for row: int in [0] + rows:
		var slots := _row_slots[row]
		var from := slots.bsearch(_cuts[piece])
		var to := slots.bsearch(_cuts[piece + 1])
		var is_apron := row_first.is_empty()
		row_first.append(vertices.size())
		var taken := PackedInt32Array()
		var step := maxi(FAR_STRIDE / (FLANK_STRIDES[row] if row < FLANK_STRIDES.size() else _land_stride), 1) if from_afar else 1
		var k := from
		while true:
			var index := _row_start[row] + k
			vertices.append(_points[index] - Vector3(0.0, APRON, 0.0) if is_apron else _points[index])
			normals.append(_normals[index])
			shares.append(_flank_shares[index])
			traits.append(_flank_traits[index])
			taken.append(slots[k])
			if k == to:
				break
			k = mini(k + step, to)
		row_slots.append(taken)
	var key := Vector2i(piece, int(from_afar))
	if _flank_indices.has(key):
		indices = _flank_indices[key]
	else:
		for row in range(row_first.size() - 1):
			_stitch(indices, row_first[row], row_slots[row], row_first[row + 1], row_slots[row + 1])
		_flank_indices[key] = indices
	return _new_mesh(vertices, normals, shares, traits, indices)


## Eyes are somewhere in these boxes: over the terrain, a little beyond its rim
## and up to where a drone flies. (A long mountain takes several, each no higher
## than its part of it)
func _place_eyes() -> void:
	_eyes.clear()
	_eye_rooms.clear()
	var boxes := ceili((_half_line + 1.0) / 256.0)
	var half_width := minf(absf(_rim[0].x - _middle.x), absf(_rim[0].z - _middle.z)) + EYES_BEYOND
	var length := (_half_line + half_width) / boxes
	for box in range(boxes):
		var along := -_half_line - half_width + (2.0 * box + 1.0) * length
		var from := clampi(floori((along - length + _half_line) / LEVEL_STEP) - 1, 0, _tops.size() - 1)
		var to := clampi(ceili((along + length + _half_line) / LEVEL_STEP) + 1, 0, _tops.size() - 1)
		var high := _lowest
		for k in range(from, to + 1):
			high = maxf(high, _tops[k])
		var half_height := (high + EYES_ABOVE - _lowest) * 0.5
		var place := _axis * along
		_eyes.append(Vector3(_middle.x + place.x, _lowest + half_height, _middle.z + place.y))
		var size := _axis.abs() * length + Vector2(_axis.y, _axis.x).abs() * half_width
		_eye_rooms.append(Vector3(size.x, half_height, size.y))


## The land all round, without the slopes that nobody on the mountain can see. It
## is one mesh whose triangles run from the inside outwards: wherever one stands,
## what is nearer is drawn first, and in fog, when the sky comes through, no two
## ridges are laid over each other (see the shader)
func _land_mesh() -> ArrayMesh:
	var first_row := FLANK_ROWS.size() - 1
	var width := _row_slots[first_row].size()
	var vertices := _points.slice(_row_start[first_row])
	var normals := _normals.slice(_row_start[first_row])
	var shares := _land_shares.duplicate()
	var indices := PackedInt32Array()
	# The curtain of haze behind it all, up to the height of any eye (see the
	# shader, which knows it by its normals)
	for index in range(_row_start[_row_start.size() - 1], _points.size()):
		vertices.append(Vector3(_points[index].x, _highest + 250.0, _points[index].z))
		normals.append(Vector3.DOWN)
		shares.append(Color(0.0, 0.0, 0.0, 0.0))
	var rows := _row_start.size() - first_row + 1
	for row in range(rows - 1):
		var a := row * width
		for k in range(width - 1):
			var a0 := vertices[a]
			var a1 := vertices[a + 1]
			var b0 := vertices[a + width]
			var b1 := vertices[a + width + 1]
			# Cut the square along its flatter diagonal: ridges stay sharp
			if absf(a1.y - b0.y) <= absf(a0.y - b1.y):
				if _is_seen(a0, b0, a1):
					indices.append_array([a, a + width, a + 1])
				if _is_seen(a1, b0, b1):
					indices.append_array([a + 1, a + width, a + width + 1])
			else:
				if _is_seen(a0, b0, b1):
					indices.append_array([a, a + width, a + width + 1])
				if _is_seen(a0, b1, a1):
					indices.append_array([a, a + width + 1, a + 1])
			a += 1
	return _new_mesh(vertices, normals, shares, PackedVector2Array(), indices)


## Does the triangle show its face to any eye?
func _is_seen(a: Vector3, b: Vector3, c: Vector3) -> bool:
	var normal := (c - a).cross(b - a)
	var sides := normal.abs()
	for k in range(_eyes.size()):
		if normal.dot(_eyes[k] - a) + sides.dot(_eye_rooms[k]) > 0.0:
			return true
	return false


## Triangles between two rows of points, inside and outside, whose points need
## not lie opposite each other: slots say how far along the row each one is
static func _stitch(indices: PackedInt32Array, inner: int, inner_slots: PackedInt32Array, outer: int, outer_slots: PackedInt32Array) -> void:
	var a := 0
	var b := 0
	var last_a := inner_slots.size() - 1
	var last_b := outer_slots.size() - 1
	while a < last_a or b < last_b:
		# Go on along the row that is behind
		if b < last_b and (a == last_a or outer_slots[b + 1] <= inner_slots[a + 1]):
			indices.append_array([inner + a, outer + b, outer + b + 1])
			b += 1
		else:
			indices.append_array([inner + a, outer + b, inner + a + 1])
			a += 1


static func _new_mesh(vertices: PackedVector3Array, normals: PackedVector3Array, shares: PackedColorArray, traits: PackedVector2Array, indices: PackedInt32Array) -> ArrayMesh:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = shares
	if not traits.is_empty():
		arrays[Mesh.ARRAY_TEX_UV] = traits
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


# =============================================================================
# TREES
# =============================================================================

## The forest goes on beyond the rim: the simplest conifers on the first few
## hundred metres of the flanks, thinner the further away
func _plant_trees() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = _seed + 6
	var stands := FastNoiseLite.new()
	stands.seed = _seed + 7
	stands.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	stands.frequency = 1.0 / 60.0
	stands.fractal_octaves = 2
	var placed: Array[Array] = [[], []]
	var rows := PackedInt32Array()
	for row in range(1, _row_away.size() - 1):
		if _row_away[row] < TREE_REACH and _row_slots[row].size() == _row_slots[row + 1].size():
			rows.append(row)
	for attempt in range(MAX_TREES * 7):
		if tree_places.size() >= MAX_TREES:
			break
		var away := lerpf(TREES_FROM, TREE_REACH, pow(rng.randf(), 1.4))
		var row := rows[rows.size() - 1]
		for candidate in rows:
			if _row_away[candidate + 1] >= away:
				row = candidate
				break
		var width := _row_slots[row].size()
		var k := rng.randi_range(0, width - 2)
		var a0 := _row_start[row] + k
		var b0 := _row_start[row + 1] + k
		# Somewhere on one of the two triangles of this square, cut as it is drawn:
		# the flanks from here to the next point of the next row, the land along
		# the flatter diagonal
		var along := rng.randf()
		var out := clampf((away - _row_away[row]) / (_row_away[row + 1] - _row_away[row]), 0.0, 1.0)
		var size_draw := rng.randf()
		var spin := rng.randf() * TAU
		var style := 0 if rng.randf() < 0.6 else 1
		var place := Vector3.ZERO
		var a := _points[a0]
		var a1 := _points[a0 + 1]
		var b := _points[b0]
		var b1 := _points[b0 + 1]
		var on_land := row >= FLANK_ROWS.size() - 1
		var is_drawn := true
		if on_land and absf(a1.y - b.y) <= absf(a.y - b1.y):
			if along + out <= 1.0:
				place = a + (a1 - a) * along + (b - a) * out
				is_drawn = _is_seen(a, b, a1)
			else:
				place = b1 + (b - b1) * (1.0 - along) + (a1 - b1) * (1.0 - out)
				is_drawn = _is_seen(a1, b, b1)
		elif along <= out:
			place = a + (b - a) * out + (b1 - b) * along
			is_drawn = not on_land or _is_seen(a, b, b1)
		else:
			place = a + (a1 - a) * along + (b1 - a1) * out
			is_drawn = not on_land or _is_seen(a, b1, a1)
		# (Nor on a slope that nobody sees and that is not drawn)
		if _normals[a0].y < 0.79 or _normals[b0 + 1].y < 0.79 or not is_drawn:
			continue
		var stand := stands.get_noise_2d(place.x, place.z)
		var under := (_treeline - place.y) / 60.0 + 0.8 * stand
		if under < 0.0 or stand < -0.12:
			continue
		var height := lerpf(4.0, 13.0, minf(under, 1.0)) * lerpf(0.7, 1.25, size_draw)
		var basis := Basis(Vector3.UP, spin).scaled(Vector3.ONE * height)
		var transform := Transform3D(basis, place - Vector3(0.0, 0.03 * height, 0.0))
		placed[style].append(transform)
		tree_places.append(transform)
	if tree_places.is_empty():
		return
	_tree_material = ScatterMeshes.foliage_material()
	for style in range(2):
		if placed[style].is_empty():
			continue
		var forest := MultiMesh.new()
		forest.transform_format = MultiMesh.TRANSFORM_3D
		forest.mesh = ScatterMeshes.build_conifer(_seed + 8 + style, style, lerpf(0.8, 0.45, _warmth), 0)
		forest.instance_count = placed[style].size()
		for i in range(placed[style].size()):
			forest.set_instance_transform(i, placed[style][i])
		var instance := MultiMeshInstance3D.new()
		instance.name = "Forest%d" % style
		instance.multimesh = forest
		instance.material_override = _tree_material
		instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(instance)
		_trees.append(instance)
		triangle_count += forest.instance_count * _triangles_of(forest.mesh)


static func _triangles_of(mesh: ArrayMesh) -> int:
	var indexed := mesh.surface_get_array_index_len(0)
	return (indexed if indexed > 0 else mesh.surface_get_array_len(0)) / 3
