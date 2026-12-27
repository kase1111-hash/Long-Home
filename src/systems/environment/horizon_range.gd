class_name HorizonRange
extends Node3D
## Everything round the playable square: the mountain's own flanks running on
## beyond its rim, the valley below them with its forests, meadows and a frozen
## lake, and the massifs of the range all round, in three depths with gaps
## between them.
##
## It is one landscape, laid out in rows of points round the square like the
## rings of a tree. The first row is the rim itself, vertex by vertex, so there
## is no gap and no step to see from inside; its first hundred metres are drawn
## with the terrain's own material (the "Flank" meshes), and what lies further
## out with horizon_ground.gdshader (the "Land" mesh). Conifers of the
## smallest kind stand on the flanks where the forest of the mountain goes on.
##
## Built once for each mountain from seeded noise and a handful of peaks, always
## the same for the same mountain. Purely to look at: nothing here has a
## collider or casts a shadow.

# =============================================================================
# CONSTANTS
# =============================================================================

const LAND_SHADER: Shader = preload("res://src/systems/environment/horizon_ground.gdshader")

## The landscape ends this far from the middle (metres). It has melted into the
## sky a little before that, and lies within the 4 km the camera sees even from
## the opposite corner of the square
const OUTER_RADIUS := 3480.0
const MELT_FROM := 2950.0

## Rows of the flanks: metres from the rim, and how many rim vertices lie between
## two points of the row
const FLANK_ROWS: Array[float] = [0.0, 2.5, 6.0, 11.0, 18.0, 27.0, 38.0, 51.0, 66.0, 83.0, 102.0]
const FLANK_STRIDES: Array[int] = [1, 1, 2, 2, 2, 4, 4, 4, 4, 4, 4]
const LAND_STRIDE := 4

## All of the rim (_read_rim)
const EVERYWHERE := Rect2(-1.0e6, -1.0e6, 2.0e6, 2.0e6)

## The rows go round the square at first and round a circle from here on (metres
## from the rim)
const ROUND_FROM := 60.0
const ROUND_AT := 330.0

## An apron hangs from the rim behind the edge of the terrain: the coarser
## meshes of the terrain cut the corners of the rim (metres)
const APRON := 14.0

## The valley floor lies this far below the lowest playable ground
const VALLEY_DEPTH := 330.0

## How steep the flanks fall (metres per metre): the faces, and the ridges that
## run out from the mountain to its neighbours
const FACE_FALL := 0.8
const RIDGE_FALL := 0.2

## The flanks are worked out as far as this from the rim (metres); by then the
## valley floor or a neighbour has met them
const FLANK_REACH := 900.0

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

## The lake: metres from the middle of the square to its middle, and half its
## length and width
const LAKE_AWAY := 1120.0
const LAKE_LENGTH := 330.0
const LAKE_WIDTH := 190.0

## A massif of the range
class Peak:
	var x := 0.0
	var z := 0.0
	var top := 0.0
	## The same place as seen from the middle: direction (radians) and metres
	var angle := 0.0
	var away := 0.0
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

## Meshes of the flanks (one for each side, in the terrain's material) and of
## the land beyond, and the trees
var _flanks: Array[MeshInstance3D] = []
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
## How steeply the ground leaves the square there (metres per metre)
var _rim_slope: PackedFloat32Array = PackedFloat32Array()
## Where each side of the square begins in the rim (and the end of the last)
var _corners: PackedInt32Array = PackedInt32Array()

## The landscape: rows of points one after another
var _points: PackedVector3Array = PackedVector3Array()
var _normals: PackedVector3Array = PackedVector3Array()
## First point of each row, its distance from the rim, and the rim vertices its
## points belong to
var _row_start: PackedInt32Array = PackedInt32Array()
var _row_away: PackedFloat32Array = PackedFloat32Array()
var _row_slots: Array[PackedInt32Array] = []
## What the flanks are made of, as the terrain's material reads it
var _flank_shares: PackedColorArray = PackedColorArray()
var _flank_traits: PackedVector2Array = PackedVector2Array()
## By side: the triangles of its mesh, which stay the same whatever its heights
var _flank_indices: Dictionary = {}
## What the land is made of, as horizon_ground.gdshader reads it, one entry for
## each point from the last row of the flanks on
var _land_shares: PackedColorArray = PackedColorArray()

var _middle := Vector3.ZERO
var _lowest := 0.0
var _highest := 0.0
var _floor := 0.0
var _treeline := 0.0
var _snow_line := 0.0
var _warmth := 0.5
var _seed := 0
## Direction in which the valley opens (radians), and the middle of the lake
var _down := 0.0
var _lake := Vector2.ZERO
var _peaks: Array[Peak] = []
## Ridges that run out from the mountain: direction (radians) and how marked
var _ridges: Array[Vector2] = []

## Shares and traits for each GameEnums.SurfaceType (TerrainGenerator)
var _type_shares: PackedColorArray = PackedColorArray()
var _type_traits: PackedVector2Array = PackedVector2Array()

## The terrain it was built for (TerrainService.load_serial)
var _built_serial: int = -1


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
	if terrain == null or terrain.generator == null or terrain.chunks.is_empty() or terrain.load_serial == _built_serial:
		return
	var started := Time.get_ticks_usec()
	_built_serial = terrain.load_serial
	_clear()
	_read_mountain(terrain)
	_read_rim(terrain)
	_lay_out_rows()
	_raise_peaks()
	_shape_flanks()
	_shape_land()
	_find_normals(_row_start.size())
	_paint_flanks()
	_paint_land()
	_build_meshes(terrain)
	_plant_trees()
	_dress_land(terrain)
	build_ms = roundi((Time.get_ticks_usec() - started) / 1000.0)
	print("[HorizonRange] %s: %d massifs, valley floor at %.0f m, %.1f k triangles and %d trees in %d ms" % [
		terrain.current_mountain, _peaks.size(), _floor, triangle_count / 1000.0, tree_places.size(), build_ms
	])


## The ground at the rim may have changed (an avalanche, a fallen bridge): let
## the flanks begin at its new heights again. Only what lies outside the change
## is worked out anew
func follow_rim(terrain: TerrainService) -> void:
	if terrain == null or terrain.load_serial != _built_serial or _flanks.is_empty():
		return
	# (A vertex leans with its neighbours)
	var area := terrain.changed_area.grow(1.5 * terrain.chunk_size / terrain.chunk_resolution)
	var inside := Rect2(_rim[0].x, _rim[0].z, 0.0, 0.0).expand(Vector2(_rim[_corners[2]].x, _rim[_corners[2]].z)).grow(-0.01)
	if inside.encloses(area):
		return
	# (Copies: a packed array is handed on by reference)
	var old := _rim.duplicate()
	var old_shares := _rim_shares.duplicate()
	var old_traits := _rim_traits.duplicate()
	var old_normals := _rim_normals.duplicate()
	_read_rim(terrain, area)
	var sides := {}
	# What is to be done again: the changed parts of the rim and a little more to
	# either side, since the slopes outside lean with their neighbours
	var count := _rim.size() - 1
	var again := PackedByteArray()
	again.resize(count + 1)
	for i in range(_rim.size()):
		# (Beside an edit a vertex may stay where it is and still lean another
		# way, and fresh debris on snow is snow of another kind)
		if _rim[i].y == old[i].y and _rim_normals[i] == old_normals[i] and _rim_shares[i] == old_shares[i] and _rim_traits[i] == old_traits[i]:
			continue
		for beside in range(i - LAND_STRIDE, i + LAND_STRIDE + 1):
			again[posmod(beside, count)] = 1
	again[count] = again[0]
	for side in range(4):
		if again.slice(_corners[side], _corners[side + 1] + 1).count(1) > 0:
			sides[side] = true
	if sides.is_empty():
		return
	# The change dies away over the first few rows
	for row in range(FLANK_ROWS.size()):
		var part := 1.0 - smoothstep(0.0, 30.0, FLANK_ROWS[row])
		if part <= 0.0:
			break
		var slots := _row_slots[row]
		for k in range(slots.size()):
			if again[slots[k]] == 0:
				continue
			if row == 0:
				_points[k] = _rim[slots[k]]
			else:
				_points[_row_start[row] + k].y += (_rim[slots[k]].y - old[slots[k]].y) * part
	_find_normals(FLANK_ROWS.size(), again)
	_paint_flanks(again)
	for side: int in sides:
		_flanks[side].mesh = _flank_mesh(side)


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
	_floor = _lowest - VALLEY_DEPTH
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
	_type_shares = terrain.generator._type_shares
	_type_traits = terrain.generator._type_traits


## The edge of the terrain, vertex by vertex, exactly as TerrainGenerator draws it
func _read_rim(terrain: TerrainService, area: Rect2 = EVERYWHERE) -> void:
	var first := Vector2i(1 << 20, 1 << 20)
	var last := -first
	for coords: Vector2i in terrain.chunks:
		first = Vector2i(mini(first.x, coords.x), mini(first.y, coords.y))
		last = Vector2i(maxi(last.x, coords.x), maxi(last.y, coords.y))
	var corner_chunk: TerrainChunk = terrain.chunks.get(first, terrain.chunks.values()[0])
	var cell := corner_chunk.cell_size
	var res := corner_chunk.resolution
	var origin := Vector2(corner_chunk.world_origin.x, corner_chunk.world_origin.z)
	var width := (last.x - first.x + 1) * res
	var depth := (last.y - first.y + 1) * res
	_middle = Vector3(origin.x + width * cell * 0.5, 0.0, origin.y + depth * cell * 0.5)
	_corners = PackedInt32Array([0, width, width + depth, 2 * width + depth, 2 * (width + depth)])
	var count := _corners[4]
	_rim.resize(count + 1)
	_rim_shares.resize(count + 1)
	_rim_traits.resize(count + 1)
	_rim_normals.resize(count + 1)
	_rim_slope.resize(count + 1)
	var into: Array[Vector2i] = [Vector2i(0, 1), Vector2i(-1, 0), Vector2i(0, -1), Vector2i(1, 0)]
	var height := 0.0
	for i in range(count):
		# Once round, clockwise seen from above, from the corner of least x and z
		var side := 0
		while i >= _corners[side + 1]:
			side += 1
		var along := i - _corners[side]
		var gx: int = [along, width, width - along, 0][side]
		var gz: int = [0, along, depth, depth - along][side]
		if not area.has_point(Vector2(origin.x + gx * cell, origin.y + gz * cell)):
			height = _rim[i].y
			continue
		var coords := Vector2i(mini(gx / res, last.x - first.x), mini(gz / res, last.y - first.y))
		var x := gx - coords.x * res
		var z := gz - coords.y * res
		coords += first
		# (Where a chunk is missing the rim goes on level)
		if terrain.chunks.has(coords):
			height = terrain.get_grid_height(coords, x, z)
			_rim_normals[i] = Vector3(
				terrain.get_grid_height(coords, x - 1, z) - terrain.get_grid_height(coords, x + 1, z),
				2.0 * cell,
				terrain.get_grid_height(coords, x, z - 1) - terrain.get_grid_height(coords, x, z + 1)
			).normalized()
			var inside := into[side] * 8
			_rim_slope[i] = clampf((height - terrain.get_grid_height(coords, x + inside.x, z + inside.y)) / (8.0 * cell), -1.0, 0.7)
			var ground := terrain.get_grid_cell(coords, x, z)
			var type: int = ground.surface_type
			_rim_shares[i] = _type_shares[type]
			_rim_traits[i] = _type_traits[type]
			# Below the snow line the rock is bare
			if ground.elevation < _snow_line and type >= GameEnums.SurfaceType.ROCK and type != GameEnums.SurfaceType.MIXED:
				_rim_traits[i].x = 0.0
		else:
			_rim_normals[i] = Vector3.UP
			_rim_slope[i] = 0.0
			_rim_shares[i] = Color(1.0, 0.0, 0.0, 0.0)
			_rim_traits[i] = Vector2.ZERO
		_rim[i] = Vector3(origin.x + gx * cell, height, origin.y + gz * cell)
	_rim[count] = _rim[0]
	_rim_shares[count] = _rim_shares[0]
	_rim_traits[count] = _rim_traits[0]
	_rim_normals[count] = _rim_normals[0]
	_rim_slope[count] = _rim_slope[0]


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
# THE SHAPE OF THE LAND
# =============================================================================

## Where the points of each row lie, seen from above
func _lay_out_rows() -> void:
	var count := _corners[4]
	# The direction of each rim vertex from the middle, and of as many vertices
	# spread evenly round a circle
	var angles := PackedFloat32Array()
	var radii := PackedFloat32Array()
	angles.resize(count + 1)
	radii.resize(count + 1)
	var mean_radius := 0.0
	var start := atan2(_rim[0].z - _middle.z, _rim[0].x - _middle.x)
	for i in range(count + 1):
		var from_middle := Vector2(_rim[i].x - _middle.x, _rim[i].z - _middle.z)
		angles[i] = start + fposmod(from_middle.angle() - start + 0.0001, TAU) - 0.0001
		radii[i] = from_middle.length()
		mean_radius += radii[i]
	angles[count] = start + TAU
	mean_radius /= count + 1

	_row_away = PackedFloat32Array(FLANK_ROWS)
	var away := FLANK_ROWS[FLANK_ROWS.size() - 1]
	while mean_radius + away < OUTER_RADIUS:
		away += maxf(25.0, (mean_radius + away) * 0.036)
		_row_away.append(minf(away, OUTER_RADIUS - mean_radius))

	_row_slots.clear()
	_row_start.clear()
	var slots_by_stride := {}
	var total := 0
	for row in range(_row_away.size()):
		var stride: int = FLANK_STRIDES[row] if row < FLANK_STRIDES.size() else LAND_STRIDE
		if not slots_by_stride.has(stride):
			var slots := PackedInt32Array()
			for side in range(4):
				for i in range(_corners[side], _corners[side + 1], stride):
					slots.append(i)
			slots.append(count)
			slots_by_stride[stride] = slots
		_row_slots.append(slots_by_stride[stride])
		_row_start.append(total)
		total += _row_slots[row].size()

	_points.resize(total)
	for row in range(_row_away.size()):
		var slots := _row_slots[row]
		var at := _row_start[row]
		away = _row_away[row]
		var round_part := smoothstep(ROUND_FROM, ROUND_AT, away)
		var even := TAU / (slots.size() - 1)
		for k in range(slots.size()):
			var i := slots[k]
			var angle := lerpf(angles[i], start + even * k, round_part)
			var radius := lerpf(radii[i] + away, mean_radius + away, round_part)
			_points[at + k] = Vector3(_middle.x + cos(angle) * radius, _floor, _middle.z + sin(angle) * radius)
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
	var up := atan2(_rim[top_at].z - _middle.z, _rim[top_at].x - _middle.x)
	_down = atan2(_rim[low_at].z - _middle.z, _rim[low_at].x - _middle.x)
	_ridges = [Vector2(up, 1.0)]
	# A second, lower ridge on the side where there is more room for it
	var side := signf(wrapf(_down - up, -PI, PI))
	_ridges.append(Vector2(up - side * rng.randf_range(1.5, 1.9), rng.randf_range(0.55, 0.8)))
	_lake = Vector2(_middle.x, _middle.z) + Vector2.from_angle(_down + rng.randf_range(-0.25, 0.25)) * LAKE_AWAY

	# The neighbours at the end of the two ridges
	_add_peak(rng, up, rng.randf_range(1330.0, 1450.0), _highest + rng.randf_range(110.0, 170.0))
	_add_peak(rng, _ridges[1].x, rng.randf_range(1400.0, 1550.0), _highest + rng.randf_range(-40.0, 40.0))
	# Low ones close by, middling ones behind them, high ones on the skyline.
	# (Metres from the middle, how many, how often one is left out, how high)
	for ring: Array in [
		[1640.0, 7, 0.3, -130.0, 10.0],
		[2150.0, 10, 0.2, -80.0, 220.0],
		[2900.0, 15, 0.13, 80.0, 470.0],
	]:
		var phase := rng.randf() * TAU
		for k in range(ring[1]):
			var angle: float = phase + TAU * (k + rng.randf_range(-0.3, 0.3)) / ring[1]
			var away: float = ring[0] * rng.randf_range(0.93, 1.07)
			var top: float = _highest + rng.randf_range(ring[3], ring[4])
			if rng.randf() < ring[2]:
				continue
			# The valley stays open below base camp, and nothing stands in
			# front of the two neighbours
			var room := 0.5 * (1.0 - smoothstep(1500.0, 3000.0, away)) + 0.12
			if absf(wrapf(angle - _down, -PI, PI)) < room * 1.3:
				continue
			if away < 2000.0 and (absf(wrapf(angle - up, -PI, PI)) < 0.6 or absf(wrapf(angle - _ridges[1].x, -PI, PI)) < 0.45):
				continue
			_add_peak(rng, angle, away, top)


func _add_peak(rng: RandomNumberGenerator, angle: float, away: float, top: float) -> void:
	var peak := Peak.new()
	peak.angle = angle
	peak.away = away
	peak.x = _middle.x + cos(angle) * away
	peak.z = _middle.z + sin(angle) * away
	peak.top = top
	peak.ridges = 3 if rng.randf() < 0.65 else 4
	peak.turn = rng.randf() * TAU
	peak.bend = rng.randf_range(-0.7, 0.7)
	# The colder the range, the steeper
	peak.face_fall = rng.randf_range(1.0, 1.3) + 0.12 * (1.0 - _warmth)
	peak.ridge_fall = rng.randf_range(0.5, 0.75)
	peak.reach = (top - _floor) / (peak.face_fall * (1.0 - PEAK_HOLLOW))
	# One face in two holds a glacier, on a cold range nearly every one
	if rng.randf() < 0.95 - 0.5 * _warmth:
		# It flows down between two ridges, on the side that is seen
		var toward := angle + PI + rng.randf_range(-0.6, 0.6)
		var part := TAU / peak.ridges
		peak.glacier = peak.turn + part * (roundf((toward - peak.turn) / part - 0.5) + 0.5)
	_peaks.append(peak)


## The flanks: they leave the rim as steeply as the ground does there, turn over
## into faces and ridges, and break up into ribs and gullies further down
func _shape_flanks() -> void:
	var count := _corners[4]
	var raw := PackedFloat32Array()
	raw.resize(count + 1)
	for i in range(count + 1):
		raw[i] = _rim[i].y
	var near := _smoothed(raw, 5)
	var broad := _smoothed(raw, 32)
	var slope := _smoothed(_rim_slope, 10)

	var ribs := FastNoiseLite.new()
	ribs.seed = _seed
	ribs.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	ribs.frequency = 1.0
	ribs.fractal_type = FastNoiseLite.FRACTAL_RIDGED
	ribs.fractal_octaves = 3
	var bumps := FastNoiseLite.new()
	bumps.seed = _seed + 1
	bumps.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	bumps.frequency = 1.0 / 26.0
	bumps.fractal_octaves = 2

	# How steeply each part of the flank falls in the end
	var fall := PackedFloat32Array()
	fall.resize(count + 1)
	for i in range(count + 1):
		var angle := atan2(_rim[i].z - _middle.z, _rim[i].x - _middle.x)
		var ridge := 0.0
		for line in _ridges:
			ridge = maxf(ridge, line.y * exp(-absf(wrapf(angle - line.x, -PI, PI)) / 0.24))
		# Towards the valley the ground goes on more gently
		var gentle := 1.0 - smoothstep(0.35, 1.1, absf(wrapf(angle - _down, -PI, PI)))
		var face := FACE_FALL * (1.0 + 0.22 * ribs.get_noise_2d(cos(angle) * 1.3 + 9.0, sin(angle) * 1.3)) * (1.0 - 0.32 * gentle)
		fall[i] = lerpf(face, RIDGE_FALL, ridge)

	for row in range(1, _row_away.size()):
		var away := _row_away[row]
		if away > FLANK_REACH:
			break
		var slots := _row_slots[row]
		var at := _row_start[row]
		var to_near := smoothstep(0.0, 14.0, away)
		var to_broad := smoothstep(10.0, 95.0, away)
		var carried := 24.0 * (1.0 - exp(-away / 24.0))
		var fallen := away - 42.0 * (1.0 - exp(-away / 42.0))
		var rib_height := 24.0 * smoothstep(5.0, 110.0, away) + 34.0 * smoothstep(90.0, 380.0, away)
		var bump_height := 1.3 * smoothstep(0.0, 10.0, away) + 4.0 * smoothstep(10.0, 80.0, away)
		var down := away / 330.0
		for k in range(slots.size() - 1):
			var i := slots[k]
			var point := _points[at + k]
			var height := lerpf(lerpf(raw[i], near[i], to_near), broad[i], to_broad)
			height += slope[i] * carried - fall[i] * fallen
			# Ribs run down the fall line: the noise is drawn out that way
			var out_x := point.x - _middle.x
			var out_z := point.z - _middle.z
			var to_unit := 5.2 / sqrt(out_x * out_x + out_z * out_z)
			height += rib_height * (ribs.get_noise_3d(out_x * to_unit, down, out_z * to_unit) - 0.25)
			height += bump_height * bumps.get_noise_2dv(Vector2(point.x, point.z))
			point.y = height
			_points[at + k] = point
		_points[at + slots.size() - 1] = _points[at]


## The valley, the massifs and the lake, joined to the foot of the flanks
func _shape_land() -> void:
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
	_land_shares.resize(_points.size() - _row_start[first_row])
	_land_shares.fill(Color(0.0, 0.0, 0.0, 0.0))
	var start := atan2(_rim[0].z - _middle.z, _rim[0].x - _middle.x)
	var lake_along := Vector2.from_angle(_down + PI * 0.5)
	for row in range(first_row, _row_away.size()):
		var away := _row_away[row]
		if away < 200.0:
			continue
		var at := _row_start[row]
		var count := _row_slots[row].size() - 1
		var radius := Vector2(_points[at].x - _middle.x, _points[at].z - _middle.z).length()
		var land := PackedFloat32Array()
		var bend := PackedFloat32Array()
		var ice := PackedFloat32Array()
		land.resize(count)
		bend.resize(count)
		ice.resize(count)
		land.fill(-INF)
		# (The middle of the valley, and side valleys that rise away from it)
		var rise := maxf(radius - 1300.0, 0.0) * 0.045
		for k in range(count):
			var point := _points[at + k]
			bend[k] = rolling.get_noise_2d(point.x, point.z)

		# The massifs, each only over the part of the row that it reaches
		if away >= ROUND_AT:
			var even := TAU / count
			for peak in _peaks:
				var gap := absf(radius - peak.away)
				if gap >= peak.reach:
					continue
				var cosine := (radius * radius + peak.away * peak.away - peak.reach * peak.reach) / (2.0 * radius * peak.away)
				var half := acos(clampf(cosine, -1.0, 1.0))
				var half_ridges := 0.5 * peak.ridges
				for slot in range(ceili((peak.angle - half - start) / even), floori((peak.angle + half - start) / even) + 1):
					var k := posmod(slot, count)
					var point := _points[at + k]
					var dx := point.x - peak.x
					var dz := point.z - peak.z
					var distance := sqrt(dx * dx + dz * dz)
					var part := distance / peak.reach
					if part >= 1.0:
						continue
					var around := atan2(dz, dx)
					var turned := around - peak.turn + peak.bend * part + 0.5 * bend[k]
					# 0 on a ridge, 1 in the middle of a face
					var face := absf(sin(half_ridges * turned))
					face = maxf(face * (2.0 - face), part * part)
					var fall := lerpf(peak.ridge_fall, peak.face_fall, face)
					var height := peak.top - distance * fall * (1.0 - PEAK_HOLLOW * part)
					if height > land[k]:
						land[k] = height
						ice[k] = 0.0
						if peak.glacier > -10.0:
							var beside := absf(wrapf(around - peak.glacier + peak.bend * part + 0.5 * bend[k], -PI, PI)) * half_ridges
							ice[k] = (1.0 - smoothstep(0.35, 0.75, beside)) * smoothstep(0.12, 0.25, part) * (1.0 - smoothstep(0.5, 0.62, part))

		for k in range(count):
			var point := _points[at + k]
			var ridge := rough.get_noise_2d(point.x, point.z)
			var ground := _floor + 26.0 * bend[k] + rise * (1.0 + bend[k])
			var height := land[k]
			var above := clampf((height - _floor) / 380.0, 0.0, 1.0)
			# Spurs and gullies, more of them the higher the ground; ice fills them
			height += above * (1.0 - 0.8 * ice[k]) * 120.0 * (ridge - 0.35)
			height = _join(height, ground, 45.0)
			if away < FLANK_REACH:
				# (Close to the rim only the flank counts)
				var held := height - 500.0 * (1.0 - smoothstep(200.0, 420.0, away))
				height = _join(point.y, held, 60.0)
			# The lake lies level
			var to_lake := Vector2(point.x - _lake.x, point.z - _lake.y)
			var beside_lake := Vector2(to_lake.dot(lake_along) / LAKE_LENGTH, to_lake.cross(lake_along) / LAKE_WIDTH).length()
			height = lerpf(_floor - 8.0, height, smoothstep(1.05, 1.7, beside_lake))
			point.y = height
			_points[at + k] = point
			_land_shares[at + k - _row_start[first_row]] = Color(0.0, ice[k] * above, 0.0, clampf(ridge * 0.5 + 0.5, 0.0, 1.0))
		_points[at + count] = _points[at]
		_land_shares[at + count - _row_start[first_row]] = _land_shares[at - _row_start[first_row]]
	_point_the_summits(start)


## The rows pass a summit by on either side, which would leave it with a flat
## top: the nearest point of the nearest row moves onto it
func _point_the_summits(start: float) -> void:
	for peak in _peaks:
		var row := 0
		var gap := INF
		for candidate in range(FLANK_ROWS.size(), _row_start.size() - 1):
			var at := _row_start[candidate]
			var from_row := absf(Vector2(_points[at].x - _middle.x, _points[at].z - _middle.z).length() - peak.away)
			if from_row < gap:
				gap = from_row
				row = candidate
		var count := _row_slots[row].size() - 1
		var k := posmod(roundi((peak.angle - start) / TAU * count), count)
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
	var everywhere := only.is_empty()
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
		var slots := _row_slots[row]
		var before := size - 2
		for k in range(size - 1):
			if not everywhere and only[slots[k]] == 0:
				before = k
				continue
			var out := _points[outside + k] - _points[inside + k]
			var along := _points[at + k + 1] - _points[at + before]
			_normals[at + k] = along.cross(out).normalized()
			before = k
		_normals[at + size - 1] = _normals[at]


# =============================================================================
# WHAT IT IS MADE OF
# =============================================================================

## The flanks, in the shares and traits of the terrain's own material: like the
## ground at the rim at first, rock where it is steep and where the wind has
## blown it clear, snow elsewhere
func _paint_flanks(only: PackedByteArray = PackedByteArray()) -> void:
	var everywhere := only.is_empty()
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
		for k in range(slots.size()):
			var i := slots[k]
			if not everywhere and only[i] == 0:
				continue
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
			var meadow := 1.0 - smoothstep(20.0, 75.0, point.y - _floor)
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
	_land_material.set_shader_parameter("middle", Vector3(_middle.x, lerpf(_lowest, _highest, 0.5), _middle.z))
	_land_material.set_shader_parameter("melt_from", MELT_FROM)
	_land_material.set_shader_parameter("melt_at", OUTER_RADIUS - 60.0)
	_land_material.set_shader_parameter("snow_on_trees", lerpf(0.75, 0.35, _warmth))
	var along := Vector2.from_angle(_down + PI * 0.5)
	_land_material.set_shader_parameter("lake_middle", _lake)
	_land_material.set_shader_parameter("lake_along", along / LAKE_LENGTH)
	_land_material.set_shader_parameter("lake_across", Vector2(-along.y, along.x) / LAKE_WIDTH)


# =============================================================================
# MESHES
# =============================================================================

func _build_meshes(terrain: TerrainService) -> void:
	for side in range(4):
		var flank := _new_instance("Flank%d" % side, _flank_mesh(side))
		flank.material_override = terrain.generator.terrain_material
		_flanks.append(flank)
	_land = _new_instance("Land", _land_mesh())
	_land.material_override = _land_material


func _new_instance(label: String, mesh: ArrayMesh) -> MeshInstance3D:
	var instance := MeshInstance3D.new()
	instance.name = label
	instance.mesh = mesh
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(instance)
	triangle_count += (mesh.surface_get_array_index_len(0)) / 3
	return instance


## The part of the first rows that lies before one side of the square
func _flank_mesh(side: int) -> ArrayMesh:
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var shares := PackedColorArray()
	var traits := PackedVector2Array()
	var indices := PackedInt32Array()
	# The apron under the rim comes first, looking inwards
	var row_slots: Array[PackedInt32Array] = []
	var row_first := PackedInt32Array()
	for row in range(-1, FLANK_ROWS.size()):
		var slots := _row_slots[maxi(row, 0)]
		var from := slots.bsearch(_corners[side])
		var to := slots.bsearch(_corners[side + 1]) + 1
		var at := _row_start[maxi(row, 0)]
		row_first.append(vertices.size())
		row_slots.append(slots.slice(from, to))
		vertices.append_array(_points.slice(at + from, at + to))
		normals.append_array(_normals.slice(at + from, at + to))
		shares.append_array(_flank_shares.slice(at + from, at + to))
		traits.append_array(_flank_traits.slice(at + from, at + to))
		if row < 0:
			for i in range(vertices.size()):
				vertices[i].y -= APRON
	if _flank_indices.has(side):
		indices = _flank_indices[side]
	else:
		for row in range(row_first.size() - 1):
			_stitch(indices, row_first[row], row_slots[row], row_first[row + 1], row_slots[row + 1])
		_flank_indices[side] = indices
	return _new_mesh(vertices, normals, shares, traits, indices)


## The land all round, without the slopes that nobody in the square can see. It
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
	# Eyes are somewhere in this box: over the terrain, up to where a drone flies
	var eyes := Vector3(_middle.x, lerpf(_lowest, _highest + 150.0, 0.5), _middle.z)
	var size := Vector3(absf(_rim[0].x - _middle.x), (_highest + 150.0 - _lowest) * 0.5, absf(_rim[0].z - _middle.z))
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
				if _is_seen(a0, b0, a1, eyes, size):
					indices.append_array([a, a + width, a + 1])
				if _is_seen(a1, b0, b1, eyes, size):
					indices.append_array([a + 1, a + width, a + width + 1])
			else:
				if _is_seen(a0, b0, b1, eyes, size):
					indices.append_array([a, a + width, a + width + 1])
				if _is_seen(a0, b1, a1, eyes, size):
					indices.append_array([a, a + width + 1, a + 1])
			a += 1
	return _new_mesh(vertices, normals, shares, PackedVector2Array(), indices)


## Does the triangle show its face to any eye in the box?
static func _is_seen(a: Vector3, b: Vector3, c: Vector3, eyes: Vector3, size: Vector3) -> bool:
	var normal := (c - a).cross(b - a)
	return normal.dot(eyes - a) + normal.abs().dot(size) > 0.0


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
		if row >= FLANK_ROWS.size() - 1 and absf(a1.y - b.y) <= absf(a.y - b1.y):
			if along + out <= 1.0:
				place = a + (a1 - a) * along + (b - a) * out
			else:
				place = b1 + (b - b1) * (1.0 - along) + (a1 - b1) * (1.0 - out)
		elif along <= out:
			place = a + (b - a) * out + (b1 - b) * along
		else:
			place = a + (a1 - a) * along + (b1 - a1) * out
		if _normals[a0].y < 0.79 or _normals[b0 + 1].y < 0.79:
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
